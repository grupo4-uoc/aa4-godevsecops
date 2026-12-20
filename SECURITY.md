# Política de seguridad

Si encuentras una vulnerabilidad en este proyecto, **no abras una issue pública**.
Usa *Security › Report a vulnerability* (aviso privado) o escribe al líder del grupo.

- Las dependencias se vigilan con Dependabot y govulncheck.
- El código se analiza en cada PR con gosec, staticcheck, CodeQL y gitleaks.
- Los secretos solo se guardan en los secretos cifrados de GitHub (por entorno) y en `/etc/aa4` en el servidor.
