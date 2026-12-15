package services

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// #3428：担保协议签署件的**私有存储**。
//
// 为什么单独一套构造：`/uploads` 由 Go 的 `Static("/uploads", …)` 与 nginx
// `location /uploads/ { root … }` 直接按路径回文件（无鉴权），所以签署件
// **不能**落在静态根 `./uploads` 下的任何位置——Go 层 403 拦不住 nginx 直连。
//
// 存储策略（计划 D-Design 2 / D3）：
//   - STORAGE_MODE=local（缺省）：`AGREEMENT_SIGNED_DIR`（缺省 `./uploads_private`）
//     为根的独立 LocalStorage，构造时做路径包含守卫（落在静态根内 → error）。
//   - STORAGE_MODE=oss / dual：OSS 私有桶（`agreements_signed/` 前缀）；
//     `OSS_PRIVATE_BUCKET` 缺失 → error（**禁止**回落公共桶）。
//   - dual 模式的本地冷备同样落到私有目录（不得写回 `./uploads/media`）。
//
// 读取只经鉴权端点（`MediaStorage.Read`），响应载荷不含任何存储路径。

const (
	// AgreementSignedKeyPrefix 是签署件在私有桶/私有目录下的统一前缀。
	AgreementSignedKeyPrefix = "agreements_signed/"
	// #3427：模板原件与订单实例 PDF 的私有前缀（同样不得落入公开静态根）。
	AgreementTemplateKeyPrefix = "agreements_template/"
	AgreementInstanceKeyPrefix = "agreements_instance/"
	// agreementSignedDirEnv 是本地私有目录的环境变量名。
	agreementSignedDirEnv = "AGREEMENT_SIGNED_DIR"
	// defaultAgreementSignedDir 是本地私有目录缺省值（静态根 `./uploads` 之外）。
	defaultAgreementSignedDir = "./uploads_private"
	// publicStaticUploadsRoot 是公开静态根（backend/main.go Static("/uploads", …)）。
	publicStaticUploadsRoot = "./uploads"
)

// AgreementSignedKey 返回签署件的存储 key：`agreements_signed/<order_id>/<n><ext>`。
//
// n 为上传序号（upload_count），因此同一订单的历次上传互不覆盖，历史材料
// 仍可按 key 追溯（GC 豁免）。
func AgreementSignedKey(orderID string, uploadCount int, ext string) string {
	if ext == "" {
		ext = ".bin"
	}
	if !strings.HasPrefix(ext, ".") {
		ext = "." + ext
	}
	return fmt.Sprintf("%s%s/%d%s", AgreementSignedKeyPrefix, orderID, uploadCount, ext)
}

// AgreementTemplateKey 返回模板原件的私有存储 key：`agreements_template/<id><ext>`。
func AgreementTemplateKey(id, ext string) string {
	if ext == "" {
		ext = ".docx"
	}
	if !strings.HasPrefix(ext, ".") {
		ext = "." + ext
	}
	return fmt.Sprintf("%s%s%s", AgreementTemplateKeyPrefix, id, ext)
}

// AgreementInstanceKey 返回订单实例 PDF 的私有存储 key：
// `agreements_instance/<order_id>.pdf`。
func AgreementInstanceKey(orderID string) string {
	return fmt.Sprintf("%s%s.pdf", AgreementInstanceKeyPrefix, orderID)
}

// AgreementSignedDir 返回本地私有目录（未设置时返回缺省值）。
func AgreementSignedDir() string {
	dir := strings.TrimSpace(os.Getenv(agreementSignedDirEnv))
	if dir == "" {
		return defaultAgreementSignedDir
	}
	return dir
}

// NewSignedAgreementStorage 按 STORAGE_MODE 构造签署件私有存储。
//
// 任何无法保证私有的配置都返回 error（fail-closed）：调用方必须 500，
// 不得把签署件写进公开目录或公共桶。
func NewSignedAgreementStorage() (MediaStorage, error) {
	dir := AgreementSignedDir()
	if err := assertOutsideStaticRoot(dir); err != nil {
		return nil, err
	}

	mode := strings.ToLower(strings.TrimSpace(os.Getenv("STORAGE_MODE")))
	if mode == "" {
		mode = "local"
	}
	if mode != "dual" && mode != "oss" {
		return NewLocalStorageAt(dir), nil
	}

	if strings.TrimSpace(os.Getenv("OSS_ENDPOINT")) == "" || strings.TrimSpace(os.Getenv("OSS_BUCKET")) == "" {
		return nil, fmt.Errorf("STORAGE_MODE=%s requires OSS_ENDPOINT and OSS_BUCKET for private signed agreements", mode)
	}
	if strings.TrimSpace(os.Getenv("OSS_PRIVATE_BUCKET")) == "" {
		return nil, fmt.Errorf("STORAGE_MODE=%s requires OSS_PRIVATE_BUCKET: signed agreements must not fall back to the public bucket", mode)
	}
	ossStorage, err := NewOSSStorage()
	if err != nil {
		return nil, fmt.Errorf("build private OSS storage: %w", err)
	}
	if ossStorage.privateBucket == nil {
		return nil, fmt.Errorf("OSS private bucket unavailable (OSS_PRIVATE_BUCKET=%q)", os.Getenv("OSS_PRIVATE_BUCKET"))
	}
	if mode == "oss" {
		return ossStorage, nil
	}
	return NewDualStorage(ossStorage, NewLocalStorageAt(dir)), nil
}

// NewAgreementFileStorage 按 STORAGE_MODE 构造模板/实例的私有存储。
//
// 与 NewSignedAgreementStorage 同款守卫：私有目录落在静态根内、或 OSS 缺私有桶
// 一律返回 error（fail-closed），不得回落公开目录/公共桶。
func NewAgreementFileStorage() (MediaStorage, error) {
	dir := AgreementSignedDir()
	if err := assertOutsideStaticRoot(dir); err != nil {
		return nil, err
	}

	mode := strings.ToLower(strings.TrimSpace(os.Getenv("STORAGE_MODE")))
	if mode == "" {
		mode = "local"
	}
	if mode != "dual" && mode != "oss" {
		return NewLocalStorageAt(dir), nil
	}

	if strings.TrimSpace(os.Getenv("OSS_ENDPOINT")) == "" || strings.TrimSpace(os.Getenv("OSS_BUCKET")) == "" {
		return nil, fmt.Errorf("STORAGE_MODE=%s requires OSS_ENDPOINT and OSS_BUCKET for private agreement files", mode)
	}
	if strings.TrimSpace(os.Getenv("OSS_PRIVATE_BUCKET")) == "" {
		return nil, fmt.Errorf("STORAGE_MODE=%s requires OSS_PRIVATE_BUCKET: agreement files must not fall back to the public bucket", mode)
	}
	ossStorage, err := NewOSSStorage()
	if err != nil {
		return nil, fmt.Errorf("build private OSS storage: %w", err)
	}
	if ossStorage.privateBucket == nil {
		return nil, fmt.Errorf("OSS private bucket unavailable (OSS_PRIVATE_BUCKET=%q)", os.Getenv("OSS_PRIVATE_BUCKET"))
	}
	if mode == "oss" {
		return ossStorage, nil
	}
	return NewDualStorage(ossStorage, NewLocalStorageAt(dir)), nil
}

// assertOutsideStaticRoot 保证私有目录不在公开静态根内（含相等）。
//
// 解析失败（如不可写挂载）时不阻断构造：写入阶段会显式报错，构造期只负责
// 「绝不把私有材料放进公开目录」这一条。
func assertOutsideStaticRoot(dir string) error {
	if strings.TrimSpace(dir) == "" {
		return fmt.Errorf("agreement signed storage dir is empty")
	}
	absDir, err := filepath.Abs(dir)
	if err != nil {
		return fmt.Errorf("resolve agreement signed dir %q: %w", dir, err)
	}
	absStatic, err := filepath.Abs(publicStaticUploadsRoot)
	if err != nil {
		return fmt.Errorf("resolve public static root %q: %w", publicStaticUploadsRoot, err)
	}
	if absDir == absStatic || strings.HasPrefix(absDir, absStatic+string(filepath.Separator)) {
		return fmt.Errorf("agreement signed dir %q is inside the public static root %q: signed agreements must never be publicly reachable",
			dir, publicStaticUploadsRoot)
	}
	return nil
}
