# Biblioteca municipal de Villanorte en Kubernetes

Dos servicios internos (`web` con nginx y `catalogo` con `hashicorp/http-echo`), desplegados con **Kustomize** en dos entornos (desarrollo y producción) a partir de una única base, y gestionados con un **Makefile**.

## Diagrama

```
                  namespace biblioteca-dev / biblioteca-prod
   ┌──────────────────────────────────────────────────────────────┐
   │  Service web (ClusterIP :80)  ──►  Deployment web      (nginx)│
   │                                    Pods: dev 1 · prod 3       │
   │                                                              │
   │  Service catalogo (:80 → 5678) ──► Deployment catalogo (http-echo)│
   │                                    Pods: dev 1 · prod 2       │
   └──────────────────────────────────────────────────────────────┘

   base/                    overlays/desarrollo/      overlays/produccion/
   4 manifiestos            namespace + replicas      namespace + replicas
   sin namespace            + parche de texto         + parche de texto
   part-of: biblioteca      entorno: desarrollo       + parche de memoria (x2)
                                                      entorno: produccion
```

## Uso del Makefile

```bash
make                         # help (objetivo por defecto)
make todo                    # validar + deploy + test en desarrollo
make todo ENTORNO=produccion # lo mismo en producción
make ver ENTORNO=produccion  # YAML final, sin aplicar
make estado                  # Deployments y Services en todos los namespaces
make borrar ENTORNO=produccion
```

`ENTORNO` vale `desarrollo` (por defecto) o `produccion`; cualquier otro valor da error. `deploy` espera con `rollout status` a que los dos Deployments estén listos. `test` lanza un Pod temporal con curl y falla si `web` o `catalogo` no responden por el nombre de su Service.

## Comprobaciones

Hechas en un clúster k3d (`rancher/k3s:v1.36.7-k3s1`, 1 server + 1 agent) creado solo para el laboratorio.

### 1 y 2. `make todo` en los dos entornos, a la vez, y `make test`

```
$ make todo
OK overlays/desarrollo
OK overlays/produccion
kubectl apply -k overlays/desarrollo
namespace/biblioteca-dev created
...
deployment "web" successfully rolled out
deployment "catalogo" successfully rolled out
web: OK
catalogo: Catálogo de la Biblioteca de Villanorte [DESARROLLO]

$ make todo ENTORNO=produccion
...
deployment "web" successfully rolled out
deployment "catalogo" successfully rolled out
web: OK
catalogo: Catálogo de la Biblioteca de Villanorte [PRODUCCION]
```

### 3. `make estado` (réplicas correctas en cada namespace)

```
NAMESPACE         NAME                       READY   UP-TO-DATE   AVAILABLE
biblioteca-dev    deployment.apps/catalogo   1/1     1            1
biblioteca-dev    deployment.apps/web        1/1     1            1
biblioteca-prod   deployment.apps/catalogo   2/2     2            2
biblioteca-prod   deployment.apps/web        3/3     3            3

NAMESPACE         NAME               TYPE        CLUSTER-IP      PORT(S)
biblioteca-dev    service/catalogo   ClusterIP   10.43.249.252   80/TCP
biblioteca-dev    service/web        ClusterIP   10.43.184.32    80/TCP
biblioteca-prod   service/catalogo   ClusterIP   10.43.108.227   80/TCP
biblioteca-prod   service/web        ClusterIP   10.43.217.88    80/TCP
```

### 4. Memoria de `web` duplicada en producción

```
$ make ver ENTORNO=produccion      # contenedor web
          limits:
            cpu: 100m
            memory: 128Mi
$ make ver                         # desarrollo, igual que la base
          limits:
            cpu: 100m
            memory: 64Mi
```

### 5. Cambiar la versión de nginx en un único fichero

Se edita solo `base/web-deployment.yaml` (`1.29.3-alpine` → `1.29.4-alpine`):

```
desarrollo:       - image: nginx:1.29.4-alpine
produccion:       - image: nginx:1.29.4-alpine
```

(Después se revierte el cambio; no se toca ninguna variante.)

### 6. Un fichero mal escrito en `resources` rompe `make validar`

Se cambia `web-service.yaml` por `web-servicio.yaml` en `base/kustomization.yaml`:

```
$ make todo
FALLO en overlays/desarrollo
: accumulation err='accumulating resources from 'web-servicio.yaml': ... no such file or directory'
make: *** [Makefile:28: validar] Error 1
```

`todo` se detiene en `validar`: no llega a ejecutar `deploy`, así que no se despliega nada.

Con `catalogo` a 0 réplicas, `make test` también falla (`make: *** [Makefile:39: test] Error 52`), como pide la rúbrica.

### 7. `make borrar` en los dos entornos

```
$ make borrar
namespace "biblioteca-dev" deleted
...
$ make borrar ENTORNO=produccion
namespace "biblioteca-prod" deleted
...
$ make estado
No resources found
```

Los namespaces `biblioteca-dev` y `biblioteca-prod` desaparecen de `kubectl get ns`.

## Preguntas

**1. ¿Por qué el namespace se crea en cada variante y no en la base?**
Porque el namespace es justo lo que cambia entre entornos (`biblioteca-dev` frente a `biblioteca-prod`). Si estuviera en la base, tendría un único nombre para todos y las dos variantes chocarían en el mismo namespace, o tendría que parchearlo. Así la base queda neutra, reutilizable, y cada variante decide dónde vive con `namespace.yaml` más el campo `namespace:` de su `kustomization.yaml`, que se lo aplica a todos los objetos.

**2. ¿Qué diferencia hay entre cambiar las réplicas con `replicas` y hacerlo con un parche?**
`replicas:` es un atajo de Kustomize hecho solo para eso: le doy el nombre del Deployment y un número, sin escribir YAML. Un parche es un trozo de YAML que se mezcla con el objeto y vale para cualquier campo. En mi código las réplicas (1/1 y 3/2) van con `replicas:` porque es lo más corto y claro, y el texto del catálogo (`patch-catalogo-texto.yaml`) y el límite de memoria de `web` (`patch-web-memoria.yaml`) van con parche porque `replicas:` no puede tocar `args` ni `resources`.

**3. Si mañana hubiera un entorno de pruebas, ¿qué ficheros crearía y cuáles no tocaría?**
Crearía `overlays/pruebas/` con su `kustomization.yaml` (namespace `biblioteca-test`, etiqueta `entorno: pruebas` y sus `replicas`), su `namespace.yaml` y un parche de texto con `[PRUEBAS]`. En el Makefile solo añadiría la rama `pruebas` → `biblioteca-test` en el `ifeq` del principio. No tocaría nada de `base/` ni las otras dos variantes.

## Estructura

```
biblioteca/
├── Makefile
├── README.md
├── base/            # 4 manifiestos + kustomization (part-of: biblioteca), sin namespace
└── overlays/
    ├── desarrollo/  # namespace, replicas 1/1, parche de texto
    └── produccion/  # namespace, replicas 3/2, parche de texto y de memoria
```
