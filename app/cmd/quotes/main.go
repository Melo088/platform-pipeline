// The quotes service: returns a random quote. Internal-only, called by the gateway.
package main

import (
	"encoding/json"
	"log"
	"net/http"
	"os"

	"github.com/platform-demo/platform-pipeline/app/internal/middleware"
	"github.com/platform-demo/platform-pipeline/app/internal/quotes"
	"github.com/prometheus/client_golang/prometheus/promhttp"
)

var version = "dev" // set via -ldflags at build time

func main() {
	port := os.Getenv("PORT")
	if port == "" {
		port = "8081"
	}

	mux := http.NewServeMux()
	mux.HandleFunc("GET /quote", middleware.Instrument("quotes", "/quote", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		if err := json.NewEncoder(w).Encode(quotes.Random()); err != nil {
			http.Error(w, "encoding error", http.StatusInternalServerError)
		}
	}))
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("ok"))
	})
	mux.Handle("GET /metrics", promhttp.Handler())

	log.Printf("quotes service %s listening on :%s (%d quotes loaded)", version, port, quotes.Count())
	log.Fatal(http.ListenAndServe(":"+port, mux))
}
