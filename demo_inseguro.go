package main

import "net/http"

// DEMO para la captura del informe: servidor HTTP sin timeouts (gosec G114). NO FUSIONAR.
func demoInseguro() { _ = http.ListenAndServe(":9000", nil) }

var _ = demoInseguro
