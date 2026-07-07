// The gateway service: the public entrypoint. Serves service info on /,
// proxies /api/quote to the quotes service, and exposes health + metrics.
package main

import (
	"encoding/json"
	"io"
	"log"
	"net/http"
	"os"
	"time"

	"github.com/platform-demo/platform-pipeline/app/internal/middleware"
	"github.com/prometheus/client_golang/prometheus/promhttp"
)

var version = "dev" // set via -ldflags at build time

// healthy is the switch the rollback demo flips (see `make break`): building
// an image with this set to false makes readiness probes fail, the deploy
// health gate trips, and the pipeline auto-reverts the release.
const healthy = true

func main() {
	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}
	quotesURL := os.Getenv("QUOTES_URL")
	if quotesURL == "" {
		quotesURL = "http://quotes:8081"
	}
	hostname, _ := os.Hostname()
	client := &http.Client{Timeout: 3 * time.Second}

	mux := http.NewServeMux()
	mux.HandleFunc("GET /", middleware.Instrument("gateway", "/", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]string{
			"service": "gateway",
			"version": version,
			"pod":     hostname,
		})
	}))
	mux.HandleFunc("GET /api/quote", middleware.Instrument("gateway", "/api/quote", func(w http.ResponseWriter, r *http.Request) {
		resp, err := client.Get(quotesURL + "/quote")
		if err != nil {
			http.Error(w, `{"error":"quotes service unavailable"}`, http.StatusBadGateway)
			return
		}
		defer resp.Body.Close()
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(resp.StatusCode)
		_, _ = io.Copy(w, resp.Body)
	}))
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		if !healthy {
			http.Error(w, "unhealthy", http.StatusServiceUnavailable)
			return
		}
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("ok"))
	})
	mux.Handle("GET /metrics", promhttp.Handler())

	log.Printf("gateway %s listening on :%s (quotes at %s)", version, port, quotesURL)
	log.Fatal(http.ListenAndServe(":"+port, mux))
}
