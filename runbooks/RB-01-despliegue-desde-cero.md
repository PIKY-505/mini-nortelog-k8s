# RB-01: despliegue desde cero

- **Objetivo**: levantar el entorno completo de mini-nortelog en un equipo limpio, o reconstruirlo tras borrar el clúster.
- **Duración**: menos de 1 minuto con las imágenes ya descargadas (49,8 s, medido en la prueba 7 de [`docs/pruebas.md`](../docs/pruebas.md)).
- **Riesgo**: `make destroy` borra el clúster **y los datos de PostgreSQL**. No hay copia de seguridad.

## 1. Requisitos

En WSL2 (Ubuntu) o en Linux:

```bash
docker version --format '{{.Server.Version}}'   # probado con 29.8.0
k3d version                                     # probado con v5.9.0
kubectl version --client                        # probado con v1.37.4
make --version | head -1
```

- Docker Desktop con la integración de WSL activada para Ubuntu (Settings, Resources, WSL integration).
- Al menos 4 GB de memoria libres para WSL. El clúster con todos los servicios usa unos 1,2 GB.
- El puerto 8080 libre: `ss -ltn | grep :8080` no debe devolver nada.

## 2. Preparar el repositorio

```bash
git clone https://github.com/PIKY-505/mini-nortelog-k8s.git
cd mini-nortelog-k8s
cp .env.example .env
nano .env        # cambia POSTGRES_PASSWORD
```

`.env` no se sube nunca: está en `.gitignore`.

## 3. Levantar el entorno

```bash
make cluster secret deploy test
```

| Paso | Qué hace | Cómo comprobarlo |
|------|----------|------------------|
| `make cluster` | Crea el clúster `mini-nortelog` (1 server, 2 agents) desde `k3d/cluster.yaml`. | `kubectl get nodes`: 3 nodos en `Ready`. |
| `make secret` | Crea el namespace y el Secret `postgres-secret` a partir de `.env`. | `kubectl -n mini-nortelog get secret postgres-secret` |
| `make deploy` | `kubectl apply -k k8s` y espera a que cada Deployment termine su despliegue. | `kubectl -n mini-nortelog get pods`: todos `Running` y listos. |
| `make test` | Pide las 3 URLs y falla si alguna no devuelve 2xx. | Tres líneas `OK`. |

Opcional, para no depender de Docker Hub: `make images` después de `make cluster` importa las 4 imágenes al clúster.

## 4. Comprobar desde Windows

Abre en el navegador:

- http://web.nortelog.localhost:8080
- http://envios.nortelog.localhost:8080
- http://adminer.nortelog.localhost:8080 (sistema PostgreSQL, servidor `postgres`, usuario y contraseña de `.env`)

## 5. Problemas frecuentes

- **`make cluster` dice que el clúster ya existe**: `make start` si está parado, o `make destroy` y vuelve a empezar.
- **`port is already allocated` en el 8080**: otro programa usa el puerto. Libéralo o cambia el puerto en `k3d/cluster.yaml` y en `PORT` del Makefile.
- **Pods en `ImagePullBackOff`**: los nodos no llegan a Docker Hub o se alcanzó el límite de descargas. Ejecuta `make images` y repite `make deploy`.
- **`make secret` dice que falta `.env`**: ejecuta `cp .env.example .env`.
- **`make test` falla con 404 justo después de desplegar**: Traefik aún no ha leído el Ingress. `make test` reintenta durante un minuto. Si sigue fallando, revisa `kubectl -n mini-nortelog get ingress`.
- **El navegador de Windows no abre la URL**: comprueba que `curl http://web.nortelog.localhost:8080` responde dentro de WSL. Si responde en WSL y no en Windows, reinicia WSL con `wsl --shutdown`.

## 6. Parar o borrar

- `make stop` y `make start`: paran y arrancan el clúster sin perder nada, para liberar memoria.
- `make destroy`: borra el clúster y los datos de PostgreSQL.
