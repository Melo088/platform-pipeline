package middleware

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/prometheus/client_golang/prometheus/promhttp"
)

func TestInstrumentPassesThroughAndCounts(t *testing.T) {
	handler := Instrument("test-svc", "/hello", func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusTeapot)
	})

	req := httptest.NewRequest(http.MethodGet, "/hello", nil)
	rr := httptest.NewRecorder()
	handler(rr, req)

	if rr.Code != http.StatusTeapot {
		t.Fatalf("expected status %d, got %d", http.StatusTeapot, rr.Code)
	}

	// The counter for this service/path must now be visible on /metrics.
	metricsReq := httptest.NewRequest(http.MethodGet, "/metrics", nil)
	metricsRR := httptest.NewRecorder()
	promhttp.Handler().ServeHTTP(metricsRR, metricsReq)
	if !strings.Contains(metricsRR.Body.String(), `http_requests_total{code="418",method="GET",path="/hello",service="test-svc"}`) {
		t.Fatal("expected http_requests_total series for test-svc /hello in metrics output")
	}
}
