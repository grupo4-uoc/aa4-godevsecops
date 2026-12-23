# AA4 · Pipeline DevSecOps para una aplicación en Go

Grupo 4 · 351 Puesta en Producción Segura (ASIX2).

Aplicación mínima en Go que muestra el logo del grupo en `/`. Lo que se evalúa es **cómo se pone en producción de forma segura**: repositorio protegido, CI con SAST, despliegue automático con rollback, detección de fallos y plan de recuperación.

| Rol | Persona | Responsabilidad |
|---|---|---|
| A | Marc García Bardales | Repositorio, ramas, rulesets, permisos, aprobación de producción, informe |
| B | Noa Collazo Caamaño | App Go, tests y SAST |
| C | Víctor Merino | Servidor, CI/CD y despliegue |
| D | Ferran Flores | Monitorización y DRP |

## Estructura

```
main.go, server.go, metrics.go   App (timeouts, cabeceras de seguridad, logs JSON, /healthz, /metrics)
server_test.go                   Tests
static/                          Logo y CSS (embebidos con go:embed)
Makefile                         run · test · sast · build
.github/workflows/ci-cd.yml      Test y build · SAST y dependencias · CodeQL · despliegues · aviso a Discord
.github/CODEOWNERS               Propietarios por carpeta (revisión obligatoria)
deploy/                          setup-server.sh, aa4-deploy (deploy/rollback) y unidad systemd con sandbox
monitoring/                      Watchdog (timer de systemd) y configuración de journald
scripts/                         configurar-github.sh y simular-fallos.sh
docs/                            Plan de trabajo
```

## Flujo de trabajo

Nadie hace push a `main` ni a `develop`:

```bash
git switch develop && git pull && git switch -c feature/<tarea>
# ...commits pequeños: feat: / fix: / docs: / ci: ...
make test            # y make sast si tocas Go (make tools la primera vez)
git push -u origin feature/<tarea>   # y abrir PR hacia develop con la plantilla
```

Revisión cruzada: A↔B y C↔D. Con los 3 checks en verde y la aprobación, **Squash and merge**.

- Merge en `develop` → despliegue automático a **staging** (`127.0.0.1:8081` en el servidor).
- PR `develop → main` → tras el merge, **producción** espera la aprobación de A (`:8080`).

## Uso local

```bash
make run     # http://localhost:8080
make test
make tools && make sast
make build   # dist/aa4-<commit> + .sha256
```

Más detalle por persona en [`docs/plan-de-trabajo.md`](docs/plan-de-trabajo.md).

<!-- Prueba de recuperación DRP de staging -->
