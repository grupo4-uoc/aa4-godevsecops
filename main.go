// Comando aa4: servidor HTTP mínimo que muestra el logo del grupo.
// Lo importante no es la funcionalidad sino cómo se pone en producción
// de forma segura (ver README.md).
package main

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
)

// Valores inyectados en el build con -ldflags "-X main.version=... -X main.commit=...".
// Permiten saber qué código exacto se está ejecutando en cada entorno.
var (
	version = "dev"
	commit  = "none"
)

func getenv(key, def string) string {
	if v, ok := os.LookupEnv(key); ok && v != "" {
		return v
	}
	return def
}

func main() {
	addr := getenv("AA4_ADDR", "127.0.0.1:8080")
	env := getenv("AA4_ENV", "local")

	// Logs estructurados en JSON: journald los guarda tal cual y se filtran con jq.
	logger := slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{Level: slog.LevelInfo}))
	slog.SetDefault(logger)

	srv := NewServer(addr, Config{Env: env, Version: version, Commit: commit}, logger)

	// Parada ordenada: systemd envía SIGTERM al reiniciar o desplegar.
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	errCh := make(chan error, 1)
	go func() {
		logger.Info("arrancando", "addr", addr, "env", env, "version", version, "commit", commit)
		errCh <- srv.ListenAndServe()
	}()

	select {
	case err := <-errCh:
		if err != nil && !errors.Is(err, http.ErrServerClosed) {
			logger.Error("el servidor no ha podido arrancar", "error", err)
			os.Exit(1)
		}
	case <-ctx.Done():
		logger.Info("señal recibida, cerrando conexiones")
		shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		if err := srv.Shutdown(shutdownCtx); err != nil {
			logger.Error("parada forzada", "error", err)
			os.Exit(1)
		}
		logger.Info("parado correctamente")
	}
}
