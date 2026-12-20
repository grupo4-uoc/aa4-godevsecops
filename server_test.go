package main

import (
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func newTestServer(t *testing.T) *httptest.Server {
	t.Helper()
	logger := slog.New(slog.NewJSONHandler(io.Discard, nil))
	cfg := Config{Env: "test", Version: "v-test", Commit: "abc"}
	ts := httptest.NewServer(NewHandler(cfg, logger, NewMetrics(cfg)))
	t.Cleanup(ts.Close)
	return ts
}

func get(t *testing.T, ts *httptest.Server, path string) (*http.Response, string) {
	t.Helper()
	res, err := http.Get(ts.URL + path)
	if err != nil {
		t.Fatalf("GET %s: %v", path, err)
	}
	defer res.Body.Close()
	body, err := io.ReadAll(res.Body)
	if err != nil {
		t.Fatalf("leyendo %s: %v", path, err)
	}
	return res, string(body)
}

func TestIndexMuestraLaImagen(t *testing.T) {
	ts := newTestServer(t)
	res, body := get(t, ts, "/")
	if res.StatusCode != http.StatusOK {
		t.Fatalf("estado = %d, se esperaba 200", res.StatusCode)
	}
	if !strings.Contains(body, `<img src="/static/logo.png"`) {
		t.Error("la página no contiene la imagen")
	}
	if !strings.Contains(body, "v-test") {
		t.Error("la página no muestra la versión")
	}
}

func TestCabecerasDeSeguridad(t *testing.T) {
	ts := newTestServer(t)
	want := map[string]string{
		"Content-Security-Policy": "default-src 'none'",
		"X-Frame-Options":         "DENY",
		"X-Content-Type-Options":  "nosniff",
		"Referrer-Policy":         "no-referrer",
	}
	// Las cabeceras deben estar en todas las rutas, también en estáticos y errores.
	for _, path := range []string{"/", "/static/logo.png", "/healthz", "/no-existe"} {
		res, _ := get(t, ts, path)
		for h, v := range want {
			if got := res.Header.Get(h); !strings.Contains(got, v) {
				t.Errorf("%s: cabecera %s = %q, se esperaba que contuviera %q", path, h, got, v)
			}
		}
	}
}

func TestLogoEsPNG(t *testing.T) {
	ts := newTestServer(t)
	res, body := get(t, ts, "/static/logo.png")
	if res.StatusCode != http.StatusOK {
		t.Fatalf("estado = %d", res.StatusCode)
	}
	if ct := res.Header.Get("Content-Type"); ct != "image/png" {
		t.Errorf("Content-Type = %q, se esperaba image/png", ct)
	}
	if !strings.HasPrefix(body, "\x89PNG") {
		t.Error("el fichero no es un PNG")
	}
}

func TestSinListadoDeDirectorios(t *testing.T) {
	ts := newTestServer(t)
	res, body := get(t, ts, "/static/")
	if res.StatusCode != http.StatusNotFound {
		t.Errorf("/static/ devuelve %d, se esperaba 404", res.StatusCode)
	}
	if strings.Contains(body, "logo.png") {
		t.Error("/static/ muestra el listado de ficheros")
	}
}

func TestHealthz(t *testing.T) {
	ts := newTestServer(t)
	res, body := get(t, ts, "/healthz")
	if res.StatusCode != http.StatusOK || !strings.Contains(body, `"status":"ok"`) {
		t.Fatalf("healthz = %d %s", res.StatusCode, body)
	}
}

func TestMetricas(t *testing.T) {
	ts := newTestServer(t)
	get(t, ts, "/")
	get(t, ts, "/no-existe")
	res, body := get(t, ts, "/metrics")
	if ct := res.Header.Get("Content-Type"); !strings.HasPrefix(ct, "text/plain") {
		t.Errorf("Content-Type = %q, se esperaba text/plain", ct)
	}
	for _, s := range []string{`aa4_http_responses_total{code="2xx"} 1`, `aa4_http_responses_total{code="4xx"} 1`, `aa4_build_info{env="test"`} {
		if !strings.Contains(body, s) {
			t.Errorf("faltan métricas: %q", s)
		}
	}
}

func TestMetodoNoPermitido(t *testing.T) {
	ts := newTestServer(t)
	res, err := http.Post(ts.URL+"/", "text/plain", strings.NewReader("x"))
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	if res.StatusCode != http.StatusMethodNotAllowed {
		t.Errorf("POST / = %d, se esperaba 405", res.StatusCode)
	}
}

func TestTimeoutsConfigurados(t *testing.T) {
	srv := NewServer(":0", Config{}, slog.New(slog.NewJSONHandler(io.Discard, nil)))
	if srv.ReadHeaderTimeout == 0 || srv.ReadTimeout == 0 || srv.WriteTimeout == 0 || srv.IdleTimeout == 0 {
		t.Error("el servidor tiene algún timeout sin configurar")
	}
}

func TestGetenv(t *testing.T) {
	t.Setenv("AA4_PRUEBA", "valor")
	if got := getenv("AA4_PRUEBA", "def"); got != "valor" {
		t.Errorf("getenv = %q", got)
	}
	if got := getenv("AA4_NO_DEFINIDA", "def"); got != "def" {
		t.Errorf("getenv sin variable = %q", got)
	}
}
