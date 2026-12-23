package main

import "strings"

// sanitizeLog elimina los saltos de línea de un valor que viene del usuario
// antes de escribirlo en el log, para que no pueda inyectar entradas falsas
// (CWE-117, regla go/log-injection de CodeQL).
func sanitizeLog(s string) string {
	s = strings.ReplaceAll(s, "\n", "")
	s = strings.ReplaceAll(s, "\r", "")
	return s
}
