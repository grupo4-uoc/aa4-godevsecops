package main

import (
	"strings"
	"testing"
)

func TestSanitizeLog(t *testing.T) {
	got := sanitizeLog("/admin\n{\"level\":\"ERROR\",\"msg\":\"falso\"}\r\n")
	if strings.ContainsAny(got, "\r\n") {
		t.Fatalf("quedan saltos de línea: %q", got)
	}
	if sanitizeLog("/static/logo.png") != "/static/logo.png" {
		t.Fatal("una ruta normal no debe cambiar")
	}
}
