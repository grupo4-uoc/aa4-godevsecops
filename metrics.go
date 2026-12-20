package main

import (
	"fmt"
	"net/http"
	"sync/atomic"
	"time"
)

// Metrics guarda contadores sencillos y los expone en formato de texto de
// Prometheus. No usa librerías externas: menos dependencias, menos CVE.
type Metrics struct {
	cfg     Config
	start   time.Time
	total   atomic.Uint64
	byClass [6]atomic.Uint64 // índice = primera cifra del código (1xx..5xx)
}

// NewMetrics crea los contadores y anota la hora de arranque.
func NewMetrics(cfg Config) *Metrics {
	return &Metrics{cfg: cfg, start: time.Now()}
}

// Observe cuenta una respuesta según su código HTTP.
func (m *Metrics) Observe(status int) {
	m.total.Add(1)
	if c := status / 100; c >= 1 && c <= 5 {
		m.byClass[c].Add(1)
	}
}

// ServeHTTP devuelve las métricas para Prometheus o para el watchdog.
func (m *Metrics) ServeHTTP(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "text/plain; version=0.0.4; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")

	out := fmt.Sprintf("# HELP aa4_build_info Versión desplegada.\n# TYPE aa4_build_info gauge\naa4_build_info{env=%q,version=%q,commit=%q} 1\n", m.cfg.Env, m.cfg.Version, m.cfg.Commit)
	out += fmt.Sprintf("# HELP aa4_uptime_seconds Segundos desde el arranque.\n# TYPE aa4_uptime_seconds gauge\naa4_uptime_seconds %d\n", int64(time.Since(m.start).Seconds()))
	out += fmt.Sprintf("# HELP aa4_http_requests_total Peticiones atendidas.\n# TYPE aa4_http_requests_total counter\naa4_http_requests_total %d\n", m.total.Load())
	out += "# HELP aa4_http_responses_total Respuestas por clase de código.\n# TYPE aa4_http_responses_total counter\n"
	for c := 1; c <= 5; c++ {
		out += fmt.Sprintf("aa4_http_responses_total{code=\"%dxx\"} %d\n", c, m.byClass[c].Load())
	}

	// Si el cliente corta la conexión no hay nada útil que hacer con el error,
	// y el texto se genera aquí sin datos del usuario, así que no hay XSS.
	_, _ = w.Write([]byte(out)) // #nosec G104 -- si el cliente corta la conexión no hay acción posible
}
