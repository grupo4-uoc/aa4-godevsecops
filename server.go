package main

import (
	"embed"
	"encoding/json"
	"html/template"
	"io/fs"
	"log/slog"
	"net/http"
	"strings"
	"time"
)

// La imagen y la hoja de estilos van dentro del binario: un único fichero
// que desplegar y nada que la aplicación tenga que leer del disco.
//
//go:embed static
var staticFiles embed.FS

// Config describe el entorno en el que corre la aplicación.
type Config struct {
	Env     string
	Version string
	Commit  string
}

const pageTitle = "AA4 · Grupo 4 · Puesta en producción segura"

var indexTmpl = template.Must(template.New("index").Parse(`<!DOCTYPE html>
<html lang="es">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{{.Title}}</title>
<link rel="stylesheet" href="/static/style.css">
</head>
<body>
<main>
<h1>{{.Title}}</h1>
<img src="/static/logo.png" alt="Logo del Grupo 4" width="480" height="300">
<p>Entorno: <strong>{{.Env}}</strong> · Versión: <code>{{.Version}}</code></p>
</main>
</body>
</html>
`))

// NewServer devuelve el http.Server configurado con timeouts, rutas y middlewares.
func NewServer(addr string, cfg Config, logger *slog.Logger) *http.Server {
	return &http.Server{
		Addr:    addr,
		Handler: NewHandler(cfg, logger, NewMetrics(cfg)),
		// Timeouts contra Slowloris y conexiones colgadas (gosec G112).
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      10 * time.Second,
		IdleTimeout:       60 * time.Second,
		MaxHeaderBytes:    1 << 16,
	}
}

// NewHandler monta las rutas y aplica las capas de seguridad, logs y métricas.
func NewHandler(cfg Config, logger *slog.Logger, m *Metrics) http.Handler {
	sub, err := fs.Sub(staticFiles, "static")
	if err != nil {
		panic(err) // solo falla si el embed está mal escrito: error de compilación en la práctica
	}

	mux := http.NewServeMux()

	mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("Cache-Control", "no-store")
		data := struct{ Title, Env, Version string }{pageTitle, cfg.Env, cfg.Version}
		if err := indexTmpl.Execute(w, data); err != nil {
			logger.Error("error al generar la página", "error", err)
		}
	})

	mux.Handle("GET /static/", noDirListing(http.StripPrefix("/static/", http.FileServerFS(sub))))

	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		_ = json.NewEncoder(w).Encode(map[string]string{
			"status": "ok", "env": cfg.Env, "version": cfg.Version, "commit": cfg.Commit,
		})
	})

	mux.Handle("GET /metrics", m)

	return securityHeaders(logRequests(logger, m, mux))
}

// noDirListing evita que /static/ devuelva el listado de ficheros.
func noDirListing(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if strings.HasSuffix(r.URL.Path, "/") {
			http.NotFound(w, r)
			return
		}
		next.ServeHTTP(w, r)
	})
}

// securityHeaders añade las cabeceras de seguridad a todas las respuestas.
func securityHeaders(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("Content-Security-Policy", "default-src 'none'; img-src 'self'; style-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'")
		h.Set("X-Frame-Options", "DENY")
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
		h.Set("Cross-Origin-Opener-Policy", "same-origin")
		next.ServeHTTP(w, r)
	})
}

type statusRecorder struct {
	http.ResponseWriter
	status int
}

func (s *statusRecorder) WriteHeader(code int) {
	s.status = code
	s.ResponseWriter.WriteHeader(code)
}

// logRequests escribe una línea JSON por petición y alimenta las métricas.
// El handler JSON de slog escapa los valores, así que una ruta maliciosa
// no puede inyectar líneas falsas en el log.
func logRequests(logger *slog.Logger, m *Metrics, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		rec := &statusRecorder{ResponseWriter: w, status: http.StatusOK}
		next.ServeHTTP(rec, r)

		m.Observe(rec.status)
		level := slog.LevelInfo
		switch {
		case rec.status >= 500:
			level = slog.LevelError
		case rec.status >= 400:
			level = slog.LevelWarn
		}
		logger.Log(r.Context(), level, "request",
			"method", r.Method,
			"path", sanitizeLog(r.URL.Path),
			"status", rec.status,
			"duration_ms", time.Since(start).Milliseconds(),
			"remote", r.RemoteAddr,
		)
	})
}
