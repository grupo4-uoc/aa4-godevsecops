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
4. **Acceso a staging.** GitHub Actions llega a Linux 1 por el bastión mediante `ProxyJump`. Usar una segunda clave exclusiva para el bastión, sin sesión interactiva y con el reenvío local limitado al puerto SSH de Linux 1. Autorizar la clave pública de `deployer` en Linux 1 con `restrict`. No subir claves privadas al repositorio ni incluirlas en capturas.
5. **Identidad de los servidores.** Comparar cada huella de `ssh-keygen -lf known_hosts` con la de `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` en la consola del servidor correspondiente. Conservar en `SSH_KNOWN_HOSTS` las dos líneas completas de claves públicas verificadas. Para un puerto no estándar usar `[host]:puerto` y para el puerto 22 la dirección sin corchetes.
6. **Secretos por entorno.** Configurar en `staging` los siguientes nueve secretos.

   | Uso | Secretos |
   | --- | --- |
   | Linux 1 | `SSH_HOST` (IP privada), `SSH_PORT`, `SSH_USER` (`deployer`), `SSH_PRIVATE_KEY` |
   | Bastión | `SSH_BASTION_HOST`, `SSH_BASTION_PORT`, `SSH_BASTION_USER`, `SSH_BASTION_PRIVATE_KEY` |
   | Identidad de ambos servidores | `SSH_KNOWN_HOSTS` |

   Las claves privadas deben ser distintas, completas y aptas para uso no interactivo. Retirar las copias temporales tras configurar el entorno. Producción conserva la conexión directa con sus cinco secretos originales y la aprobación manual. El aviso usa `DISCORD_WEBHOOK_URL` del repositorio. La variable `PRODUCTION_URL` sigue siendo opcional.

7. **Verificación.** La PR ejecuta las comprobaciones de CI. Tras la fusión en `develop`, el job de staging valida los secretos y ejecuta `sudo -n /usr/local/sbin/aa4-deploy status` antes de copiar el binario y su suma SHA-256. Revisar el resultado del job y la versión de staging en Linux 1 con `sudo /usr/local/sbin/aa4-deploy status`. Para abrir `http://127.0.0.1:8081`, usar desde el PC las cuentas personales autorizadas y sustituir los marcadores del túnel por los datos del laboratorio.

   ```bash
   ssh -N -J <usuario-salto>@<bastion>:<puerto-salto> -L 127.0.0.1:8081:127.0.0.1:8081 -p <puerto-linux> <usuario-linux>@<ip-privada-linux>
   ```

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
