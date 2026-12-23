# Objetivos habituales. El pipeline de CI ejecuta lo mismo.
VERSION ?= $(shell git rev-parse --short=12 HEAD 2>/dev/null || echo dev)
COMMIT  ?= $(shell git rev-parse HEAD 2>/dev/null || echo none)
LDFLAGS := -s -w -X main.version=$(VERSION) -X main.commit=$(COMMIT)
GOBIN   := $(shell go env GOPATH)/bin

.PHONY: compile run test sast build clean tools

# Objetivo por defecto: solo compila. Las herramientas que ejecutan `make`
# sin argumentos (como el autobuild de CodeQL) no deben arrancar el servidor.
.DEFAULT_GOAL := compile

compile:
	go build ./...

run:
	AA4_ENV=local go run .

test:
	@test -z "$$(gofmt -l .)" || (echo "Ficheros sin formatear:"; gofmt -l .; exit 1)
	go vet ./...
	go test -race -cover ./...

tools:
	go install github.com/securego/gosec/v2/cmd/gosec@latest
	go install honnef.co/go/tools/cmd/staticcheck@latest
	go install golang.org/x/vuln/cmd/govulncheck@latest

sast:
	$(GOBIN)/gosec -severity medium -confidence medium ./...
	$(GOBIN)/staticcheck ./...
	$(GOBIN)/govulncheck ./...

# Binario estático, sin rutas locales y con la versión inyectada.
build:
	CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags "$(LDFLAGS)" -o dist/aa4-$(VERSION) .
	cd dist && sha256sum aa4-$(VERSION) > aa4-$(VERSION).sha256

clean:
	rm -rf dist
