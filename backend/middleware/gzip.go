package middleware

import (
	"compress/gzip"
	"io"
	"strconv"
	"strings"
	"sync"

	"github.com/gin-gonic/gin"
)

// #2995: transparent gzip for the public browsing group. The handler keeps
// writing plain JSON; the middleware only negotiates Accept-Encoding, so the
// NoCache headers set before it remain untouched. Disabled when the client
// does not advertise gzip or explicitly rejects it with q=0.

var gzipWriterPool = sync.Pool{
	New: func() interface{} {
		return gzip.NewWriter(io.Discard)
	},
}

// acceptsGzip parses an Accept-Encoding header. Case-insensitive; a bare
// token means q=1; gzip;q=0 (or an unparseable q) means rejection. An explicit
// gzip entry wins over `*`.
func acceptsGzip(header string) bool {
	gzipSeen := false
	gzipQ := 0.0
	wildcardSeen := false
	wildcardQ := 0.0
	for _, part := range strings.Split(header, ",") {
		part = strings.TrimSpace(part)
		if part == "" {
			continue
		}
		segments := strings.Split(part, ";")
		coding := strings.ToLower(strings.TrimSpace(segments[0]))
		q := 1.0
		for _, param := range segments[1:] {
			param = strings.ToLower(strings.TrimSpace(param))
			if !strings.HasPrefix(param, "q=") {
				continue
			}
			value, err := strconv.ParseFloat(strings.TrimSpace(param[2:]), 64)
			if err != nil || value < 0 || value > 1 {
				q = 0
			} else {
				q = value
			}
		}
		switch coding {
		case "gzip":
			gzipSeen = true
			gzipQ = q
		case "*":
			wildcardSeen = true
			wildcardQ = q
		}
	}
	if gzipSeen {
		return gzipQ > 0
	}
	return wildcardSeen && wildcardQ > 0
}

type gzipResponseWriter struct {
	gin.ResponseWriter
	writer *gzip.Writer
}

func (g *gzipResponseWriter) Write(data []byte) (int, error) {
	return g.writer.Write(data)
}

func (g *gzipResponseWriter) WriteString(s string) (int, error) {
	return g.writer.Write([]byte(s))
}

func (g *gzipResponseWriter) Flush() {
	_ = g.writer.Flush()
	g.ResponseWriter.Flush()
}

// Gzip compresses response bodies when the client accepts gzip. It must be
// installed after NoCache so the no-store headers are preserved.
func Gzip() gin.HandlerFunc {
	return func(c *gin.Context) {
		original := c.Writer
		header := original.Header()
		if !strings.Contains(strings.ToLower(header.Get("Vary")), "accept-encoding") {
			if header.Get("Vary") == "" {
				header.Set("Vary", "Accept-Encoding")
			} else {
				header.Set("Vary", header.Get("Vary")+", Accept-Encoding")
			}
		}
		if !acceptsGzip(c.GetHeader("Accept-Encoding")) || header.Get("Content-Encoding") != "" {
			c.Next()
			return
		}
		writer := gzipWriterPool.Get().(*gzip.Writer)
		writer.Reset(original)
		header.Set("Content-Encoding", "gzip")
		c.Writer = &gzipResponseWriter{ResponseWriter: original, writer: writer}
		defer func() {
			c.Writer = original
			_ = writer.Close()
			writer.Reset(io.Discard)
			gzipWriterPool.Put(writer)
		}()
		c.Next()
	}
}
