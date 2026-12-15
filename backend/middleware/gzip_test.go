package middleware

import (
	"bytes"
	"compress/gzip"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/require"
)

func TestGzip2995(t *testing.T) {
	cases := []struct {
		header string
		want   bool
	}{
		{"", false},
		{"gzip", true},
		{"GZIP", true},
		{"br, gzip;q=0.8", true},
		{"gzip;q=0", false},
		{"gzip;q=0.000", false},
		{"*", true},
		{"gzip;q=0, *", false},
		{"br, deflate", false},
	}
	for _, tc := range cases {
		require.Equal(t, tc.want, acceptsGzip(tc.header), "Accept-Encoding=%q", tc.header)
	}

	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(Gzip())
	router.GET("/gzip-test", func(c *gin.Context) {
		c.JSON(http.StatusOK, gin.H{"message": strings.Repeat("payload-2995 ", 100)})
	})

	// 明文基线
	plainReq := httptest.NewRequest("GET", "/gzip-test", nil)
	plainW := httptest.NewRecorder()
	router.ServeHTTP(plainW, plainReq)
	require.Equal(t, http.StatusOK, plainW.Code)
	require.Empty(t, plainW.Header().Get("Content-Encoding"))
	require.True(t, json.Valid(plainW.Body.Bytes()))

	// gzip 变体（质量值 / 大小写 / 逗号列表）
	for _, h := range []string{"gzip", "GZIP", "br, gzip;q=0.8", "*"} {
		req := httptest.NewRequest("GET", "/gzip-test", nil)
		req.Header.Set("Accept-Encoding", h)
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code)
		require.Equal(t, "gzip", w.Header().Get("Content-Encoding"), "header=%q", h)
		require.Contains(t, strings.ToLower(w.Header().Get("Vary")), "accept-encoding")
		zr, err := gzip.NewReader(bytes.NewReader(w.Body.Bytes()))
		require.NoError(t, err, "header=%q", h)
		got, err := io.ReadAll(zr)
		require.NoError(t, err)
		require.NoError(t, zr.Close())
		require.Equal(t, plainW.Body.Bytes(), got, "header=%q roundtrip", h)
	}

	// 拒绝压缩：无头 / q=0 / 仅 br → 明文且无 Content-Encoding
	for _, h := range []string{"", "gzip;q=0", "gzip;q=0, *", "br"} {
		req := httptest.NewRequest("GET", "/gzip-test", nil)
		if h != "" {
			req.Header.Set("Accept-Encoding", h)
		}
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code)
		require.Empty(t, w.Header().Get("Content-Encoding"), "header=%q", h)
		require.Equal(t, plainW.Body.Bytes(), w.Body.Bytes(), "header=%q", h)
	}
}
