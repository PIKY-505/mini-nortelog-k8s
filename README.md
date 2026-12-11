# mini-nortelog-k8s

[![CI](https://github.com/PIKY-505/mini-nortelog-k8s/actions/workflows/ci.yml/badge.svg)](https://github.com/PIKY-505/mini-nortelog-k8s/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/PIKY-505/mini-nortelog-k8s)](https://github.com/PIKY-505/mini-nortelog-k8s/releases)
[![Licencia MIT](https://img.shields.io/badge/licencia-MIT-blue)](LICENSE)

## 1. Qué es

Los servicios de NorteLog, una empresa ficticia de logística, desplegados en un clúster Kubernetes local con k3d en WSL2: web corporativa, seguimiento de envíos, PostgreSQL con datos persistentes y Adminer, publicados con el Ingress Traefik. Todo el entorno se levanta con `make cluster secret deploy test`, y la pipeline lo despliega de verdad en un clúster limpio en cada push.

> **In English**: a small Kubernetes portfolio project that runs a fictional logistics company's services on a local k3d cluster (1 server, 2 agents).
> It includes nginx, whoami, PostgreSQL with a persistent volume, Adminer and a Traefik Ingress, all declarative with Kustomize and driven by a Makefile.
> A GitHub Actions pipeline lints the manifests, scans for secrets and deploys everything to a fresh k3d cluster on every push.

## 2. Arquitectura

### Exterior: Windows, WSL y los contenedores de k3d

```mermaid
flowchart TB
  subgraph WIN["Windows 11"]
    NAV["Navegador<br/>*.nortelog.localhost:8080"]
  end
  subgraph WSL["WSL2: Ubuntu, con Docker de Docker Desktop"]
    subgraph K3D["Clúster k3d mini-nortelog: cada nodo es un contenedor Docker"]
      LB["k3d-mini-nortelog-serverlb<br/>loadbalancer, 8080 a 80"]
      S0["k3d-mini-nortelog-server-0<br/>control-plane"]
      A0["k3d-mini-nortelog-agent-0"]
      A1["k3d-mini-nortelog-agent-1"]
    end
  end
  NAV -- "localhost:8080, reenviado por WSL" --> LB
  LB -- "puerto 80: Traefik" --> S0
  LB -- "puerto 80" --> A0
  LB -- "puerto 80" --> A1
```

### Interior del clúster: namespace mini-nortelog

```mermaid
flowchart TB
  ING["Ingress nortelog<br/>(Traefik)"]
  ING -- "web.nortelog.localhost" --> SW["Service web :80"]
  ING -- "envios.nortelog.localhost" --> SE["Service envios :80"]
  ING -- "adminer.nortelog.localhost" --> SA["Service adminer :8080"]

  SW --> DW["Deployment web<br/>nginx, 2 Pods"]
  SE --> DE["Deployment envios<br/>whoami, 3 Pods<br/>readiness y liveness"]
  SA --> DA["Deployment adminer<br/>1 Pod"]

  CM[("ConfigMap web-html<br/>index.html")] -. volumen .-> DW
  DA -- "postgres:5432<br/>por nombre de Service" --> SP["Service postgres :5432"]
  SP --> DP["Deployment postgres<br/>1 Pod, Recreate"]
  SEC[("Secret postgres-secret<br/>creado desde .env")] -. envFrom .-> DP
  PVC[("PVC postgres-data<br/>1 GiB, local-path")] -. volumen .-> DP
```

## 3. Tecnologías

- **k3d v5.9.0**: crea el clúster K3s dentro de contenedores Docker, con un fichero declarativo (`k3d/cluster.yaml`). La decisión está en el [ADR 001](docs/adr/001-k3d.md).
- **K3s v1.36.7+k3s1**: distribución ligera de Kubernetes. Trae Traefik y la StorageClass `local-path`.
- **Traefik 3**: el Ingress que trae K3s. Reparte el tráfico por nombre de host.
- **nginx 1.29.3**: sirve la web corporativa desde un ConfigMap.
- **traefik/whoami v1.11.0**: simula el seguimiento de envíos y muestra qué Pod atiende cada petición.
- **PostgreSQL 17.7**: base de datos con un volumen persistente.
- **Adminer 5.4.1**: administración web de PostgreSQL.
- **Kustomize** (integrado en kubectl): agrupa todos los manifiestos para `kubectl apply -k`.
- **GNU Make**: todo el ciclo de vida del entorno con un comando por paso.
- **GitHub Actions**: valida (yamllint, kubeconform, gitleaks) y despliega en un clúster k3d real.

## 4. Requisitos previos

| Herramienta | Versión probada |
|-------------|-----------------|
| Docker | 29.8.0 (Docker Desktop con integración WSL) |
| k3d | v5.9.0 |
| kubectl | v1.37.4 |
| GNU Make | 4.4.1 |

Probado en **Windows 11 con WSL2 y Ubuntu 26.04**. El entorno completo usa unos 1,2 GB de memoria, así que conviene dejar al menos 4 GB a WSL. El puerto 8080 del equipo tiene que estar libre.

## 5. Cómo levantarlo

```bash
git clone https://github.com/PIKY-505/mini-nortelog-k8s.git
cd mini-nortelog-k8s
cp .env.example .env          # y cambia POSTGRES_PASSWORD
make cluster secret deploy test
```

Después, desde el navegador de Windows:

- Web: http://web.nortelog.localhost:8080
- Envíos: http://envios.nortelog.localhost:8080
- Adminer: http://adminer.nortelog.localhost:8080 (servidor `postgres`, usuario y contraseña de `.env`)

Otros objetivos:

| Objetivo | Qué hace |
|----------|----------|
| `make images` | Descarga las imágenes y las importa al clúster con `k3d image import` |
| `make stop` / `make start` | Para y arranca el clúster sin borrarlo |
| `make destroy` | Borra el clúster (y los datos de PostgreSQL) |

El procedimiento completo, con los problemas frecuentes, está en el runbook [RB-01](runbooks/RB-01-despliegue-desde-cero.md).

## 6. Estructura del repositorio

```text
mini-nortelog-k8s/
├── README.md
├── LICENSE                  # MIT
├── .gitignore               # .env, kubeconfig
├── .env.example
├── .yamllint.yml
├── Makefile
├── k3d/
│   └── cluster.yaml         # definición del clúster
├── k8s/
│   ├── kustomization.yaml
│   ├── namespace.yaml
│   ├── web/                 # configmap, deployment, service
│   ├── envios/              # deployment, service
│   ├── postgres/            # deployment, service, pvc (el Secret NO)
│   ├── adminer/             # deployment, service
│   └── ingress.yaml
├── docs/
│   ├── pruebas.md
│   └── adr/
│       └── 001-k3d.md
├── runbooks/
│   └── RB-01-despliegue-desde-cero.md
└── .github/workflows/
    └── ci.yml
```

## 7. Pruebas realizadas

Cada prueba, con sus comandos y su salida real, está en [docs/pruebas.md](docs/pruebas.md).

| # | Prueba | Resultado |
|---|--------|-----------|
| 1 | Autorreparación | Al borrar un Pod de la web, el Deployment crea otro listo en unos 5 s |
| 2 | Reparto de carga | 30 peticiones a Envíos: 10 a cada uno de los 3 Pods |
| 3 | Escalado | Envíos pasa de 3 a 5 réplicas y baja a 2 |
| 4 | Actualización y vuelta atrás | whoami v1.11.0 a v1.10.4 con `rollout status` y vuelta con `rollout undo` |
| 5 | Caída de un nodo | Web y PostgreSQL sin cortes, Envíos con un fallo, Adminer (1 réplica) caído 359 s hasta que se recrea en otro nodo |
| 6 | Persistencia | Los datos sobreviven a borrar el Pod y a `make stop`/`start`, y se pierden con `make destroy`: local-path los guarda en un volumen de Docker del nodo |
| 7 | Reconstrucción total | De clúster borrado a las 3 URLs funcionando en 49,8 s |

## 8. Limitaciones

Este proyecto es formativo y no es de producción:

- **k3d**: los nodos son contenedores en un único equipo. Si cae WSL o Docker, cae todo el clúster.
- **Un solo server**: el plano de control no tiene réplicas.
- **local-path**: el volumen vive dentro del contenedor del nodo. Se pierde con `make destroy` y el Pod de PostgreSQL no puede moverse a otro nodo.
- **PostgreSQL con una réplica**: sin alta disponibilidad, sin copias de seguridad y con una parada en cada actualización (estrategia Recreate).
- **Secretos**: el Secret de Kubernetes solo está codificado en base64. En producción se usaría Sealed Secrets, SOPS o un gestor externo.
- **Sin TLS ni autenticación** en el Ingress, y Adminer queda expuesto a cualquiera que llegue al puerto 8080.
- **Sin observabilidad**: no hay métricas, alertas ni logs centralizados.

## 9. Lo que he aprendido

- Un clúster entero se puede describir como código: `k3d/cluster.yaml`, los manifiestos y el Makefile bastan para reconstruirlo en menos de un minuto.
- La alta disponibilidad depende de cuántas réplicas hay y dónde están: con una sola réplica, la caída de un nodo deja el servicio parado unos 6 minutos por las tolerancias por defecto.
- Un PVC no garantiza que los datos sobrevivan: depende de dónde guarda la StorageClass los datos, y con local-path en k3d viven dentro de un contenedor.
- Una pipeline que despliega en un clúster limpio encuentra problemas que en local no se ven, como los fallos de descarga de Docker Hub que resolví con `make images`.
- **Qué mejoraría**: PostgreSQL como StatefulSet con copias de seguridad (`pg_dump` en un CronJob), Sealed Secrets o SOPS para el Secret, TLS en el Ingress con cert-manager, un PodDisruptionBudget y antiafinidad para repartir las réplicas, y métricas con Prometheus y Grafana.

## 10. Autor y licencia

Adrián Piqueras Roldán ([@PIKY-505](https://github.com/PIKY-505)), ciclo formativo de ASIR.

Distribuido con licencia [MIT](LICENSE).

> **Nota**: proyecto formativo. NorteLog es una empresa ficticia y los datos son de ejemplo.
