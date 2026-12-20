# Plan de trabajo AA4

Resumen operativo. La guía completa por persona está en la carpeta compartida del grupo.

## Estado inicial (hecho por A)

- Organización `grupo4-uoc` y repositorio público `aa4-godevsecops`.
- Ramas `main` y `develop` con rulesets sin excepciones (PR obligatoria, 1 aprobación de CODEOWNER, checks obligatorios, historial lineal, sin force push ni borrado).
- Solo squash merge y borrado automático de ramas.
- Entornos `staging` (solo `develop`) y `production` (solo `main`, aprobación de A, sin auto-aprobación).
- Secret scanning, push protection y Dependabot activos.

## B · App Go y SAST (Noa)

1. `make tools` (gosec, staticcheck, govulncheck).
2. Rama `feature/app`: cambiar `static/logo.png` si queréis otra imagen (PNG < 200 KB) y el título (`pageTitle` en `server.go`). Probar con `make run`.
3. Añadir al menos un test nuevo en `server_test.go` y llegar a más del 70 % (`go test -cover ./...`).
4. `make sast`. Corregir o justificar con `// #nosec Gxxx -- motivo` (ejemplo en `metrics.go`).
5. PR `feature/app → develop`, revisar *Security › Code scanning*.
6. Ramas de demostración (se cierran sin fusionar y se borran): `demo/test-roto`, `demo/sast` (`go http.ListenAndServe(":9000", nil)` → gosec G114), `demo/secreto` (token falso `ghp_` + 36 caracteres → push protection).

## C · Servidor y CI/CD (Víctor)

1. Datos del servidor: IP, puerto SSH, usuario con sudo, `cat /etc/os-release`, firewall, `AllowUsers`.
2. Clave exclusiva del pipeline: `ssh-keygen -t ed25519 -f deployer_ed25519 -C "github-actions-aa4" -N ""`.
3. En el servidor: `git clone` del repo, `scp` de `deployer_ed25519.pub` y `sudo bash deploy/setup-server.sh ~/deployer_ed25519.pub`. Hacer lo que indique la salida (AllowUsers, puerto 8080).
4. Comprobar: `ssh -i deployer_ed25519 -p <puerto> deployer@<ip> "sudo /usr/local/sbin/aa4-deploy status"`; sin comando debe salir `PTY allocation request failed`.
5. `ssh-keyscan -p <puerto> <ip> > known_hosts` y comparar la huella con `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`.
6. Secretos **por entorno** (`--env staging` y `--env production`): `SSH_PRIVATE_KEY`, `SSH_KNOWN_HOSTS`, `SSH_HOST`, `SSH_PORT`, `SSH_USER=deployer`. Repo: `DISCORD_WEBHOOK_URL`. Variable opcional `PRODUCTION_URL=http://<ip>:8080`. Después borrar la clave privada del PC.
7. Primer despliegue a staging al fusionar la PR de B. Túnel: `ssh -L 8081:127.0.0.1:8081 -p <puerto> <usuario>@<ip>`.
8. `systemd-analyze security aa4@production` frente a `systemd-analyze security ssh`.

## D · Monitorización y DRP (Ferran)

1. Webhook de Discord en `#aa4-alertas` → `/etc/aa4/alert.env` (permisos 600) y a C para el secreto `DISCORD_WEBHOOK_URL`.
2. journald persistente: `sudo cp monitoring/journald-aa4.conf /etc/systemd/journald.conf.d/aa4.conf && sudo systemctl restart systemd-journald`.
3. Watchdog: `systemctl list-timers aa4-watchdog.timer`, `sudo systemctl start aa4-watchdog.service`, `journalctl -u aa4-watchdog.service -n 20`.
4. Logs: `journalctl -u aa4@production -o cat | jq`, filtros por `level` y `status`.
5. Fallos: `sudo bash scripts/simular-fallos.sh <escaneo|caida|crash|logs> production`.

## Pruebas obligatorias

| # | Prueba | Responsable |
|---|---|---|
| 1 | Push directo a `main` rechazado | A |
| 2 | PR con test roto bloqueada | B |
| 3 | PR con hallazgo de gosec bloqueada | B |
| 4 | Secreto bloqueado por push protection | B |
| 5 | Rollback automático con una release que no arranca (`deadbeef0001`) y rollback manual | C |
| 6 | Alertas de escaneo, caída, recuperación y crash en Discord | D |
| 7 | Simulacro cronometrado de pérdida de staging (DRP) | D |

### Prueba 5 · release rota

```bash
mkdir roto && cd roto
printf 'package main\nimport "os"\nfunc main() { os.Exit(1) }\n' > main.go
go mod init roto && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -o aa4-deadbeef0001
sha256sum aa4-deadbeef0001 > aa4-deadbeef0001.sha256
# subir ambos al servidor y:
sudo mv aa4-deadbeef0001* /home/deployer/incoming/
sudo aa4-deploy deploy staging deadbeef0001      # falla el health check y vuelve sola
journalctl -t aa4-deploy -n 5 && cat /opt/aa4/staging/history.log
sudo aa4-deploy rollback staging                 # rollback manual
```
