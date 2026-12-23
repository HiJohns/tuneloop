package services

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log"
	"strings"
	"tuneloop-backend/database"
	"tuneloop-backend/models"

	"github.com/google/uuid"
)

// OrgImportRecord represents a parsed organization import row.
type OrgImportRecord struct {
	RowNum     int
	Name       string
	Type       string
	ParentName string
	Address    string
	Phone      string
}

type siteInfo struct {
	ID    string
	OrgID string
}

// OrgImportIAMOptions carries the caller identity and merchant anchor required
// for IAM-first organization creation during bulk site import (#3690).
type OrgImportIAMOptions struct {
	AnchorOrgID string // 商户根 org；顶层网点 IAM parent_id + 本地 sites.tenant_id 锚
	UserToken   string // 调用者 bearer token（CreateOrganizationWithToken）
	OperatorID  string // 操作者 IAM user_id
	NamespaceID string // 请求体 namespaces id（空时回退 iamClient.GetNamespace()）
	CallbackURL string // EXTERNAL_WEB_URL（与 CreateSite 同口径）
}

// ImportOrganizationsCSV imports organizations from a CSV file.
func ImportOrganizationsCSV(ctx context.Context, r io.Reader, tenantID string, iamClient *IAMClient, dryRun bool, allowMerchant bool, culture string, iamOpts OrgImportIAMOptions) (*BulkImportResult, error) {
	anchorOrgID := strings.TrimSpace(iamOpts.AnchorOrgID)
	if anchorOrgID == "" {
		return nil, fmt.Errorf("bulk import: merchant anchor org is required")
	}
	if _, err := uuid.Parse(anchorOrgID); err != nil {
		return nil, fmt.Errorf("bulk import: merchant anchor org is required")
	}
	if !dryRun && iamClient == nil {
		return nil, fmt.Errorf("bulk import: IAM client is required")
	}
	_, records, err := ParseCSV(r)
	if err != nil {
		return nil, err
	}

	// Parse records
	var orgRecords []OrgImportRecord
	for _, rec := range records {
		orgRecords = append(orgRecords, OrgImportRecord{
			RowNum:     rec.RowNum,
			Name:       strings.TrimSpace(rec.Fields["name"]),
			Type:       strings.TrimSpace(rec.Fields["type"]),
			ParentName: strings.TrimSpace(rec.Fields["parent_name"]),
			Address:    strings.TrimSpace(rec.Fields["address"]),
			Phone:      strings.TrimSpace(rec.Fields["phone"]),
		})
	}

	// Reject merchant type for non-namespace-admin users
	if !allowMerchant {
		for _, org := range orgRecords {
			if org.Type == "merchant" {
				return nil, fmt.Errorf("row %d: type 'merchant' is not allowed for your role (only namespace administrators can import merchants)", org.RowNum)
			}
		}
	}

	// Deduplicate by name (keep last)
	seen := make(map[string]int)
	for i, o := range orgRecords {
		if o.Name != "" {
			seen[o.Name] = i
		}
	}
	var deduped []OrgImportRecord
	for i, o := range orgRecords {
		if o.Name == "" || seen[o.Name] == i {
			deduped = append(deduped, o)
		}
	}
	orgRecords = deduped

	// Topological sort by parent_name so parents are processed before children
	sorted, err := topoSortOrgsByName(orgRecords)
	if err != nil {
		return nil, fmt.Errorf("failed to sort organizations by parent dependency: %w", err)
	}

	db := database.GetDB().WithContext(ctx)
	result := &BulkImportResult{}
	result.Summary.Total = len(sorted)

	// Preload existing sites
	var existingSites []models.Site
	db.Where("tenant_id = ? AND deleted_at IS NULL", tenantID).Find(&existingSites)
	existingByName := make(map[string]models.Site)
	for _, s := range existingSites {
		if s.Name != "" {
			existingByName[s.Name] = s
		}
	}

	// Track newly created/updated sites for intra-batch parent resolution
	siteByName := make(map[string]siteInfo)
	for _, s := range existingSites {
		if s.Name != "" {
			siteByName[s.Name] = siteInfo{ID: s.ID, OrgID: s.OrgID}
		}
	}

	resolveParent := func(org OrgImportRecord) (*uuid.UUID, string, error) {
		pn := strings.TrimSpace(org.ParentName)
		if pn == "" || pn == "-" {
			return nil, anchorOrgID, nil
		}
		parent, ok := siteByName[pn]
		if !ok {
			return nil, "", fmt.Errorf("row %d: parent name '%s' not found", org.RowNum, pn)
		}
		if strings.TrimSpace(parent.OrgID) == "" {
			return nil, "", fmt.Errorf("row %d: parent site '%s' has no IAM org_id", org.RowNum, pn)
		}
		pid, err := uuid.Parse(parent.ID)
		if err != nil {
			return nil, "", fmt.Errorf("row %d: invalid parent ID for '%s': %w", org.RowNum, pn, err)
		}
		return &pid, parent.OrgID, nil
	}

	for _, org := range sorted {
		if org.Name == "" {
			result.Summary.Failed++
			result.Details = append(result.Details, BulkImportDetail{
				Row:    org.RowNum,
				Key:    "",
				Action: "failed",
				Reason: "name is required",
			})
			continue
		}

		// #3260：行级 type 归一（与建店端点同口径）。拒绝行不写库、不建 IAM 组织。
		rowType, typeReject := NormalizeSiteTypeImport(org.Type)
		if typeReject != "" {
			result.Summary.Failed++
			result.Details = append(result.Details, BulkImportDetail{
				Row:    org.RowNum,
				Key:    org.Name,
				Action: "failed",
				Reason: typeReject,
			})
			continue
		}

		existingSite, exists := existingByName[org.Name]
		if !exists {
			lower := strings.ToLower(org.Name)
			for _, s := range existingSites {
				if s.Name != "" && strings.ToLower(s.Name) == lower {
					existingSite = s
					exists = true
					break
				}
			}
		}

		// #3260 D-15：类型降级判定是**单一判定点**，位于 dry-run 分支之前。
		// 预览与实跑必须给出同一个行级结论（否则 dry-run 报 updated、实跑报 failed）。
		if exists && SiteTypeImportDowngradeRejected(existingSite.Type, rowType) {
			result.Summary.Failed++
			result.Details = append(result.Details, BulkImportDetail{
				Row:    org.RowNum,
				Key:    org.Name,
				Action: "failed",
				Reason: MsgSiteTypeImmutable,
			})
			continue
		}

		// #3690：父级解析与既有行 topology 校验前移到 dry-run 之前，保证预览与实跑
		// 共享同一判定点（批内新建父站点在 dry-run 中用虚拟站点解析）。
		parentID, iamParentOrgID, pErr := resolveParent(org)
		if pErr != nil {
			result.Summary.Failed++
			result.Details = append(result.Details, BulkImportDetail{
				Row:    org.RowNum,
				Key:    org.Name,
				Action: "failed",
				Reason: pErr.Error(),
			})
			continue
		}
		if exists {
			currentParentID := existingSite.ParentID
			if (parentID == nil && currentParentID != nil) ||
				(parentID != nil && currentParentID == nil) ||
				(parentID != nil && currentParentID != nil && *parentID != *currentParentID) {
				result.Summary.Failed++
				result.Details = append(result.Details, BulkImportDetail{
					Row:    org.RowNum,
					Key:    org.Name,
					Action: "failed",
					Reason: fmt.Sprintf("topology change rejected: existing parent '%v' does not match requested parent '%s'", currentParentID, org.ParentName),
				})
				continue
			}
		}

		if dryRun {
			if exists {
				result.Summary.Updated++
				result.Details = append(result.Details, BulkImportDetail{
					Row:    org.RowNum,
					Key:    org.Name,
					Action: "updated",
					Reason: "name exists, will update",
				})
			} else {
				result.Summary.Created++
				result.Details = append(result.Details, BulkImportDetail{
					Row:    org.RowNum,
					Key:    org.Name,
					Action: "created",
					Reason: "new organization",
				})
				// #3690：dry-run 登记虚拟站点，供同批后续子行解析；不调用 IAM、不写库。
				siteByName[org.Name] = siteInfo{
					ID:    uuid.NewString(),
					OrgID: "dry-run-org-" + uuid.NewString(),
				}
			}
			continue
		}

		if exists {
			// Update existing site: org_id / parent_id 保持不变。
			updates := map[string]interface{}{
				"type":    rowType,
				"address": org.Address,
				"phone":   org.Phone,
			}
			if err := db.Model(&existingSite).Updates(updates).Error; err != nil {
				LogImportError("organization", org.RowNum, org.Name, err)
				result.Summary.Failed++
				result.Details = append(result.Details, BulkImportDetail{
					Row:    org.RowNum,
					Key:    org.Name,
					Action: "failed",
					Reason: fmt.Sprintf("update failed: %v", err),
				})
				continue
			}

			result.Summary.Updated++
			result.Details = append(result.Details, BulkImportDetail{
				Row:    org.RowNum,
				Key:    org.Name,
				Action: "updated",
			})
		} else {
			// #3690：新建行 IAM-first。先创建 IAM 组织并取真实 org_id，再写本地；
			// IAM 失败该行 failed 且不落本地；本地失败补偿删除刚创建的 IAM 组织。
			namespaceID := strings.TrimSpace(iamOpts.NamespaceID)
			if namespaceID == "" {
				namespaceID = iamClient.GetNamespace()
			}
			iamReq := &CreateOrganizationRequest{
				Name:             org.Name,
				ParentID:         iamParentOrgID,
				NamespaceID:      namespaceID,
				Address:          org.Address,
				NotificationLang: culture,
				OperatorID:       iamOpts.OperatorID,
				CallbackURL:      iamOpts.CallbackURL,
			}
			orgResp, iamErr := iamClient.CreateOrganizationWithToken(iamOpts.UserToken, iamReq)
			if iamErr != nil {
				log.Printf("[BulkImport] IAM CreateOrganization failed for %s: %v", org.Name, iamErr)
				result.Summary.Failed++
				result.Details = append(result.Details, BulkImportDetail{
					Row:    org.RowNum,
					Key:    org.Name,
					Action: "failed",
					Reason: iamCreateFailureReason(org.Name, iamErr),
				})
				continue
			}
			orgID := ""
			if orgResp != nil {
				orgID = strings.TrimSpace(orgResp.OrgID)
			}
			if orgID == "" {
				emptyErr := fmt.Errorf("IAM create failed: response missing org_id")
				log.Printf("[BulkImport] IAM CreateOrganization failed for %s: %v", org.Name, emptyErr)
				result.Summary.Failed++
				result.Details = append(result.Details, BulkImportDetail{
					Row:    org.RowNum,
					Key:    org.Name,
					Action: "failed",
					Reason: emptyErr.Error(),
				})
				continue
			}

			newSite := models.Site{
				ID:       uuid.NewString(),
				TenantID: tenantID,
				OrgID:    orgID,
				Name:     org.Name,
				Type:     rowType,
				Address:  org.Address,
				Phone:    org.Phone,
				Status:   "active",
				ParentID: parentID,
			}
			if err := db.Create(&newSite).Error; err != nil {
				LogImportError("organization", org.RowNum, org.Name, err)
				reason := fmt.Sprintf("create failed: %v", err)
				if compErr := compensateImportedOrg(iamClient, iamOpts.UserToken, orgID); compErr != nil {
					log.Printf("[BulkImport] CRITICAL: orphan org compensation failed org=%s: %v", orgID, compErr)
					reason += fmt.Sprintf("; IAM 组织补偿失败 (%s): %v", orgID, compErr)
				}
				result.Summary.Failed++
				result.Details = append(result.Details, BulkImportDetail{
					Row:    org.RowNum,
					Key:    org.Name,
					Action: "failed",
					Reason: reason,
				})
				continue
			}

			// Track for intra-batch parent resolution (real IAM org id).
			siteByName[org.Name] = siteInfo{ID: newSite.ID, OrgID: orgID}
			result.Summary.Created++
			result.Details = append(result.Details, BulkImportDetail{
				Row:    org.RowNum,
				Key:    org.Name,
				Action: "created",
			})
		}
	}

	return result, nil
}

func iamCreateFailureReason(name string, err error) string {
	if errors.Is(err, ErrOrganizationNameConflict) {
		return fmt.Sprintf("该商户下已存在同名网点「%s」，请换一个名称", name)
	}
	if errors.Is(err, ErrIAMForbidden) {
		return "权限不足：当前账号无权在该商户下创建网点"
	}
	return fmt.Sprintf("IAM create failed: %v", err)
}

// compensateImportedOrg best-effort deletes an IAM organization created during a
// bulk import whose local site insert failed (#3690). Uses caller token first and
// escalates to service credentials once on 401/403; never swallows errors.
func compensateImportedOrg(iamClient *IAMClient, userToken, orgID string) error {
	orgID = strings.TrimSpace(orgID)
	if orgID == "" {
		return fmt.Errorf("organization id is required")
	}
	if iamClient == nil {
		return fmt.Errorf("IAM client is required")
	}
	userToken = strings.TrimSpace(userToken)
	if userToken == "" {
		if err := iamClient.DeleteOrganization(orgID); err != nil {
			return err
		}
		log.Printf("[BulkImport] compensated orphan org=%s after local create failure", orgID)
		return nil
	}
	err := iamClient.DeleteOrganizationWithToken(userToken, orgID)
	if err == nil {
		log.Printf("[BulkImport] compensated orphan org=%s after local create failure", orgID)
		return nil
	}
	if !errors.Is(err, ErrIAMForbidden) {
		return err
	}
	log.Printf("[BulkImport] IAM organization delete escalated to service credentials org=%s", orgID)
	if err2 := iamClient.DeleteOrganization(orgID); err2 != nil {
		return err2
	}
	log.Printf("[BulkImport] compensated orphan org=%s after local create failure", orgID)
	return nil
}

// topoSortOrgsByName sorts organizations so parents are processed before children.
func topoSortOrgsByName(orgs []OrgImportRecord) ([]OrgImportRecord, error) {
	nameToOrg := make(map[string]OrgImportRecord)
	children := make(map[string][]string)
	inDegree := make(map[string]int)

	for _, o := range orgs {
		nameToOrg[o.Name] = o
		inDegree[o.Name] = 0
	}

	for _, o := range orgs {
		pn := strings.TrimSpace(o.ParentName)
		if pn != "" && pn != "-" {
			if _, ok := nameToOrg[pn]; ok {
				children[pn] = append(children[pn], o.Name)
				inDegree[o.Name]++
			}
		}
	}

	var queue []string
	for name, deg := range inDegree {
		if deg == 0 {
			queue = append(queue, name)
		}
	}

	var sorted []OrgImportRecord
	for len(queue) > 0 {
		name := queue[0]
		queue = queue[1:]
		sorted = append(sorted, nameToOrg[name])
		for _, child := range children[name] {
			inDegree[child]--
			if inDegree[child] == 0 {
				queue = append(queue, child)
			}
		}
	}

	if len(sorted) != len(orgs) {
		return nil, fmt.Errorf("circular dependency detected in organization hierarchy")
	}

	return sorted, nil
}
