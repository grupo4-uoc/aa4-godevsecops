package main

import "testing"

// DEMO para la captura del informe: test que falla a propósito. NO FUSIONAR.
func TestDemoFalloProvocado(t *testing.T) {
	t.Fatal("fallo provocado para demostrar que el pipeline bloquea la PR")
}
