# Pruebas de mini-nortelog

Pruebas hechas el 11 de diciembre de 2026 en Windows 11 con WSL2 (Ubuntu 26.04), Docker 29.8.0, k3d v5.9.0, kubectl v1.37.4 y K3s v1.36.7+k3s1. Cada bloque es la salida real de la terminal: la línea que empieza por `$` es el comando y lo que sigue es su salida.

| # | Prueba | Resultado |
|---|--------|-----------|
| 1 | Autorreparación | OK: el Deployment crea un Pod nuevo y está listo en unos 5 s |
| 2 | Reparto de carga | OK: 30 peticiones, 10 a cada uno de los 3 Pods |
| 3 | Escalado | OK: de 3 a 5 réplicas y después a 2 |
| 4 | Actualización y vuelta atrás | OK: v1.11.0 a v1.10.4 y `rollout undo` vuelve a v1.11.0 |
| 5 | Caída de un nodo | Web sin cortes, Envíos con un fallo, Adminer caído 359 s, PostgreSQL sin cortes |
| 6 | Persistencia | Sobrevive a borrar el Pod y a stop/start, se pierde con destroy |
| 7 | Reconstrucción total | OK: 3 URLs funcionando en 49,8 s |

## 1. Autorreparación

Se borra uno de los dos Pods de la web. El ReplicaSet detecta que hay 1 réplica de las 2 pedidas y crea otra al momento, en otro nodo.

```text
$ kubectl -n mini-nortelog get pods -l app=web -o wide
NAME                   READY   STATUS    RESTARTS   AGE   IP          NODE                         NOMINATED NODE   READINESS GATES
web-6f9db46494-klvm7   1/1     Running   0          15m   10.42.2.5   k3d-mini-nortelog-agent-1    <none>           <none>
web-6f9db46494-lsq7c   1/1     Running   0          15m   10.42.1.6   k3d-mini-nortelog-server-0   <none>           <none>

$ kubectl -n mini-nortelog delete pod/web-6f9db46494-klvm7
pod "web-6f9db46494-klvm7" deleted from mini-nortelog namespace

$ kubectl -n mini-nortelog get pods -l app=web -o wide
NAME                   READY   STATUS              RESTARTS   AGE   IP          NODE                         NOMINATED NODE   READINESS GATES
web-6f9db46494-8wzdq   0/1     ContainerCreating   0          1s    <none>      k3d-mini-nortelog-agent-0    <none>           <none>
web-6f9db46494-lsq7c   1/1     Running             0          15m   10.42.1.6   k3d-mini-nortelog-server-0   <none>           <none>

$ kubectl -n mini-nortelog rollout status deploy/web
Waiting for deployment "web" rollout to finish: 1 of 2 updated replicas are available...
deployment "web" successfully rolled out

$ kubectl -n mini-nortelog get pods -l app=web -o wide
NAME                   READY   STATUS    RESTARTS   AGE   IP          NODE                         NOMINATED NODE   READINESS GATES
web-6f9db46494-8wzdq   1/1     Running   0          5s    10.42.0.5   k3d-mini-nortelog-agent-0    <none>           <none>
web-6f9db46494-lsq7c   1/1     Running   0          15m   10.42.1.6   k3d-mini-nortelog-server-0   <none>           <none>

$ kubectl -n mini-nortelog get events --field-selector involvedObject.kind=ReplicaSet --sort-by=.lastTimestamp | tail -3
5m41s       Normal   SuccessfulCreate   replicaset/postgres-689bf5b4b7   Created pod: postgres-689bf5b4b7-6d262
2m52s       Normal   SuccessfulCreate   replicaset/adminer-77cdbfb5df    Created pod: adminer-77cdbfb5df-g67m4
5s          Normal   SuccessfulCreate   replicaset/web-6f9db46494        Created pod: web-6f9db46494-8wzdq
```

**Resultado**: el Pod `web-6f9db46494-klvm7` (agent-1) se borra y aparece `web-6f9db46494-8wzdq` (agent-0), listo en unos 5 s. El evento `SuccessfulCreate` del ReplicaSet lo confirma. La web siguió respondiendo con el otro Pod durante todo el proceso.

## 2. Reparto de carga

whoami devuelve en `Hostname` el nombre del Pod que atiende cada petición. Se hacen peticiones seguidas a `http://envios.nortelog.localhost:8080`.

```text
$ kubectl -n mini-nortelog get pods -l app=envios -o wide
NAME                      READY   STATUS    RESTARTS   AGE   IP          NODE                         NOMINATED NODE   READINESS GATES
envios-78d7f5f749-6lqk9   1/1     Running   0          12m   10.42.2.6   k3d-mini-nortelog-agent-1    <none>           <none>
envios-78d7f5f749-qb45h   1/1     Running   0          12m   10.42.0.4   k3d-mini-nortelog-agent-0    <none>           <none>
envios-78d7f5f749-z98px   1/1     Running   0          12m   10.42.1.7   k3d-mini-nortelog-server-0   <none>           <none>

$ for i in $(seq 1 9); do curl -s http://envios.nortelog.localhost:8080/ | grep Hostname; done
Hostname: envios-78d7f5f749-z98px
Hostname: envios-78d7f5f749-qb45h
Hostname: envios-78d7f5f749-6lqk9
Hostname: envios-78d7f5f749-qb45h
Hostname: envios-78d7f5f749-6lqk9
Hostname: envios-78d7f5f749-z98px
Hostname: envios-78d7f5f749-6lqk9
Hostname: envios-78d7f5f749-z98px
Hostname: envios-78d7f5f749-qb45h

$ for i in $(seq 1 30); do curl -s http://envios.nortelog.localhost:8080/ | grep Hostname; done | sort | uniq -c
     10 Hostname: envios-78d7f5f749-6lqk9
     10 Hostname: envios-78d7f5f749-qb45h
     10 Hostname: envios-78d7f5f749-z98px
```

**Resultado**: Traefik reparte por turnos (round robin) entre los 3 Pods del Service `envios`: 10 peticiones a cada uno de 30. Durante el desarrollo se vio una excepción: justo después de crear el Deployment, Traefik mandó 6 peticiones seguidas al mismo Pod, porque todavía no conocía los otros dos. A los pocos segundos ya repartía de forma pareja.

## 3. Escalado

```text
$ kubectl -n mini-nortelog scale deploy/envios --replicas=5
deployment.apps/envios scaled

$ kubectl -n mini-nortelog rollout status deploy/envios
Waiting for deployment "envios" rollout to finish: 3 of 5 updated replicas are available...
Waiting for deployment "envios" rollout to finish: 4 of 5 updated replicas are available...
deployment "envios" successfully rolled out

$ kubectl -n mini-nortelog get deploy envios
NAME     READY   UP-TO-DATE   AVAILABLE   AGE
envios   5/5     5            5           13m

$ kubectl -n mini-nortelog get pods -l app=envios -o wide
NAME                      READY   STATUS    RESTARTS   AGE   IP          NODE                         NOMINATED NODE   READINESS GATES
envios-78d7f5f749-6lqk9   1/1     Running   0          13m   10.42.2.6   k3d-mini-nortelog-agent-1    <none>           <none>
envios-78d7f5f749-9w879   1/1     Running   0          7s    10.42.2.8   k3d-mini-nortelog-agent-1    <none>           <none>
envios-78d7f5f749-kzxkh   1/1     Running   0          7s    10.42.0.6   k3d-mini-nortelog-agent-0    <none>           <none>
envios-78d7f5f749-qb45h   1/1     Running   0          13m   10.42.0.4   k3d-mini-nortelog-agent-0    <none>           <none>
envios-78d7f5f749-z98px   1/1     Running   0          13m   10.42.1.7   k3d-mini-nortelog-server-0   <none>           <none>

$ kubectl -n mini-nortelog scale deploy/envios --replicas=2
deployment.apps/envios scaled

$ kubectl -n mini-nortelog get pods -l app=envios
NAME                      READY   STATUS        RESTARTS   AGE
envios-78d7f5f749-6lqk9   1/1     Running       0          13m
envios-78d7f5f749-9w879   1/1     Terminating   0          8s
envios-78d7f5f749-kzxkh   1/1     Terminating   0          8s
envios-78d7f5f749-qb45h   1/1     Terminating   0          13m
envios-78d7f5f749-z98px   1/1     Running       0          13m

$ kubectl -n mini-nortelog get deploy envios
NAME     READY   UP-TO-DATE   AVAILABLE   AGE
envios   2/2     2            2           13m

$ kubectl -n mini-nortelog get pods -l app=envios -o wide
NAME                      READY   STATUS    RESTARTS   AGE   IP          NODE                         NOMINATED NODE   READINESS GATES
envios-78d7f5f749-6lqk9   1/1     Running   0          13m   10.42.2.6   k3d-mini-nortelog-agent-1    <none>           <none>
envios-78d7f5f749-z98px   1/1     Running   0          13m   10.42.1.7   k3d-mini-nortelog-server-0   <none>           <none>
```

**Resultado**: con 5 réplicas, el scheduler reparte los Pods nuevos entre los agents. Al bajar a 2, Kubernetes termina 3 Pods (los 2 más nuevos y uno antiguo) y el Deployment queda en `2/2`. Después se volvió a 3 réplicas con `make deploy`, que aplica lo que dice el repositorio.

## 4. Actualización y vuelta atrás

Se cambia la imagen de Envíos de `traefik/whoami:v1.11.0` a `v1.10.4` y se sigue el despliegue con `kubectl rollout status`. La anotación `kubernetes.io/change-cause` deja escrito en el historial el motivo de cada revisión.

```text
$ kubectl -n mini-nortelog get deploy envios -o wide
NAME     READY   UP-TO-DATE   AVAILABLE   AGE   CONTAINERS   IMAGES                   SELECTOR
envios   2/2     2            2           13m   whoami       traefik/whoami:v1.11.0   app=envios

$ kubectl -n mini-nortelog set image deploy/envios whoami=traefik/whoami:v1.10.4
deployment.apps/envios image updated

$ kubectl -n mini-nortelog annotate deploy/envios kubernetes.io/change-cause="cambio a traefik/whoami:v1.10.4" --overwrite
deployment.apps/envios annotated

$ kubectl -n mini-nortelog rollout status deploy/envios
Waiting for deployment "envios" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "envios" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "envios" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "envios" rollout to finish: 1 old replicas are pending termination...
Waiting for deployment "envios" rollout to finish: 1 old replicas are pending termination...
Waiting for deployment "envios" rollout to finish: 1 old replicas are pending termination...
deployment "envios" successfully rolled out

$ kubectl -n mini-nortelog get deploy envios -o wide
NAME     READY   UP-TO-DATE   AVAILABLE   AGE   CONTAINERS   IMAGES                   SELECTOR
envios   2/2     2            2           13m   whoami       traefik/whoami:v1.10.4   app=envios

$ kubectl -n mini-nortelog rollout history deploy/envios
deployment.apps/envios 
REVISION  CHANGE-CAUSE
1         versión inicial traefik/whoami:v1.11.0
2         cambio a traefik/whoami:v1.10.4


$ curl -s http://envios.nortelog.localhost:8080/api | grep -o "\"hostname\":\"[^\"]*\""
"hostname":"envios-6c9f85c458-w8wv5"

$ kubectl -n mini-nortelog rollout undo deploy/envios
Warning: resource deployments/envios was previously managed with 'kubectl apply'. Rolling back will not update the kubectl.kubernetes.io/last-applied-configuration annotation, which may cause unexpected behavior on future 'kubectl apply' operations. Consider using 'kubectl apply' with your previous configuration file instead.
deployment.apps/envios rolled back

$ kubectl -n mini-nortelog rollout status deploy/envios
Waiting for deployment "envios" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "envios" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "envios" rollout to finish: 2 old replicas are pending termination...
Waiting for deployment "envios" rollout to finish: 1 old replicas are pending termination...
Waiting for deployment "envios" rollout to finish: 1 old replicas are pending termination...
Waiting for deployment "envios" rollout to finish: 1 old replicas are pending termination...
deployment "envios" successfully rolled out

$ kubectl -n mini-nortelog get deploy envios -o wide
NAME     READY   UP-TO-DATE   AVAILABLE   AGE   CONTAINERS   IMAGES                   SELECTOR
envios   2/2     2            2           13m   whoami       traefik/whoami:v1.11.0   app=envios

$ kubectl -n mini-nortelog rollout history deploy/envios
deployment.apps/envios 
REVISION  CHANGE-CAUSE
2         cambio a traefik/whoami:v1.10.4
3         versión inicial traefik/whoami:v1.11.0
```

**Resultado**: la actualización es gradual (RollingUpdate): se crea un Pod nuevo, se espera a que su readinessProbe responda y solo entonces se borra uno antiguo, así que el servicio no se corta. `rollout undo` vuelve a la plantilla de la revisión 1, que pasa a ser la revisión 3. El aviso de kubectl recuerda que el repositorio sigue siendo la fuente de verdad: un `make deploy` posterior aplica lo que dicen los manifiestos.

## 5. Caída de un nodo

Antes de la prueba, agent-1 tenía la única réplica de Adminer y una de las tres de Envíos. Se para el nodo con `k3d node stop` y un script consulta cada 10 s el estado del nodo, el código HTTP de cada URL (000 es tiempo agotado) y si PostgreSQL acepta conexiones.

```text
$ kubectl -n mini-nortelog get pods -o wide
NAME                        READY   STATUS    RESTARTS   AGE     IP           NODE                         NOMINATED NODE   READINESS GATES
adminer-77cdbfb5df-g67m4    1/1     Running   0          4m16s   10.42.2.7    k3d-mini-nortelog-agent-1    <none>           <none>
envios-78d7f5f749-nwchm     1/1     Running   0          35s     10.42.2.10   k3d-mini-nortelog-agent-1    <none>           <none>
envios-78d7f5f749-p8tqz     1/1     Running   0          11s     10.42.1.10   k3d-mini-nortelog-server-0   <none>           <none>
envios-78d7f5f749-r9l29     1/1     Running   0          41s     10.42.0.8    k3d-mini-nortelog-agent-0    <none>           <none>
postgres-689bf5b4b7-6d262   1/1     Running   0          7m5s    10.42.1.9    k3d-mini-nortelog-server-0   <none>           <none>
web-6f9db46494-8wzdq        1/1     Running   0          89s     10.42.0.5    k3d-mini-nortelog-agent-0    <none>           <none>
web-6f9db46494-lsq7c        1/1     Running   0          16m     10.42.1.6    k3d-mini-nortelog-server-0   <none>           <none>

$ k3d node stop k3d-mini-nortelog-agent-1

# Cada 10 s: estado del nodo, código HTTP de cada URL y PostgreSQL
   1s  nodo=Ready    web=200 envios=200 adminer=000 postgres=OK
  14s  nodo=Ready    web=200 envios=000 adminer=000 postgres=OK
  30s  nodo=Ready    web=200 envios=200 adminer=000 postgres=OK
  46s  nodo=NotReady web=200 envios=200 adminer=000 postgres=OK
  59s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
  72s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
  82s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
  94s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 105s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 115s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 127s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 138s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 150s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 161s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 171s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 183s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 194s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 204s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 216s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 227s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 237s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 249s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 260s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 270s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 282s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 293s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 303s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 315s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 326s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 336s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 348s  nodo=NotReady web=200 envios=200 adminer=503 postgres=OK
 359s  nodo=NotReady web=200 envios=200 adminer=200 postgres=OK
 371s  nodo=NotReady web=200 envios=200 adminer=200 postgres=OK
 382s  nodo=NotReady web=200 envios=200 adminer=200 postgres=OK
 394s  nodo=NotReady web=200 envios=200 adminer=200 postgres=OK
 405s  nodo=NotReady web=200 envios=200 adminer=200 postgres=OK
 415s  nodo=NotReady web=200 envios=200 adminer=200 postgres=OK
 427s  nodo=NotReady web=200 envios=200 adminer=200 postgres=OK
 438s  nodo=NotReady web=200 envios=200 adminer=200 postgres=OK
 448s  nodo=NotReady web=200 envios=200 adminer=200 postgres=OK
 460s  nodo=NotReady web=200 envios=200 adminer=200 postgres=OK

$ kubectl -n mini-nortelog get pods -o wide
NAME                        READY   STATUS        RESTARTS   AGE     IP           NODE                         NOMINATED NODE   READINESS GATES
adminer-77cdbfb5df-2m5zq    1/1     Running       0          2m7s    10.42.0.9    k3d-mini-nortelog-agent-0    <none>           <none>
adminer-77cdbfb5df-g67m4    1/1     Terminating   0          12m     10.42.2.7    k3d-mini-nortelog-agent-1    <none>           <none>
envios-78d7f5f749-kftrh     1/1     Running       0          2m7s    10.42.0.10   k3d-mini-nortelog-agent-0    <none>           <none>
envios-78d7f5f749-nwchm     1/1     Terminating   0          8m26s   10.42.2.10   k3d-mini-nortelog-agent-1    <none>           <none>
envios-78d7f5f749-p8tqz     1/1     Running       0          8m2s    10.42.1.10   k3d-mini-nortelog-server-0   <none>           <none>
envios-78d7f5f749-r9l29     1/1     Running       0          8m32s   10.42.0.8    k3d-mini-nortelog-agent-0    <none>           <none>
postgres-689bf5b4b7-6d262   1/1     Running       0          14m     10.42.1.9    k3d-mini-nortelog-server-0   <none>           <none>
web-6f9db46494-8wzdq        1/1     Running       0          9m20s   10.42.0.5    k3d-mini-nortelog-agent-0    <none>           <none>
web-6f9db46494-lsq7c        1/1     Running       0          24m     10.42.1.6    k3d-mini-nortelog-server-0   <none>           <none>

$ k3d node start k3d-mini-nortelog-agent-1
INFO[0000] Starting node 'k3d-mini-nortelog-agent-1'    
# agent-1 en Ready a los 4 s

$ kubectl get nodes
NAME                         STATUS   ROLES           AGE   VERSION
k3d-mini-nortelog-agent-0    Ready    <none>          29m   v1.36.7+k3s1
k3d-mini-nortelog-agent-1    Ready    <none>          29m   v1.36.7+k3s1
k3d-mini-nortelog-server-0   Ready    control-plane   29m   v1.36.7+k3s1

$ kubectl -n mini-nortelog get pods -o wide
NAME                        READY   STATUS        RESTARTS   AGE     IP           NODE                         NOMINATED NODE   READINESS GATES
adminer-77cdbfb5df-2m5zq    1/1     Running       0          2m12s   10.42.0.9    k3d-mini-nortelog-agent-0    <none>           <none>
adminer-77cdbfb5df-g67m4    1/1     Terminating   0          12m     10.42.2.7    k3d-mini-nortelog-agent-1    <none>           <none>
envios-78d7f5f749-kftrh     1/1     Running       0          2m12s   10.42.0.10   k3d-mini-nortelog-agent-0    <none>           <none>
envios-78d7f5f749-nwchm     1/1     Terminating   0          8m31s   10.42.2.10   k3d-mini-nortelog-agent-1    <none>           <none>
envios-78d7f5f749-p8tqz     1/1     Running       0          8m7s    10.42.1.10   k3d-mini-nortelog-server-0   <none>           <none>
envios-78d7f5f749-r9l29     1/1     Running       0          8m37s   10.42.0.8    k3d-mini-nortelog-agent-0    <none>           <none>
postgres-689bf5b4b7-6d262   1/1     Running       0          15m     10.42.1.9    k3d-mini-nortelog-server-0   <none>           <none>
web-6f9db46494-8wzdq        1/1     Running       0          9m25s   10.42.0.5    k3d-mini-nortelog-agent-0    <none>           <none>
web-6f9db46494-lsq7c        1/1     Running       0          24m     10.42.1.6    k3d-mini-nortelog-server-0   <none>           <none>
```

**Resultado por servicio**:

- **Web**: siempre 200. Sus dos Pods estaban en agent-0 y server-0.
- **Envíos**: un fallo (000) a los 14 s, cuando Traefik envió una petición al Pod del nodo parado. Desde que el nodo pasa a `NotReady` (unos 46 s), el Pod sale de los endpoints del Service y todas las peticiones van a los otros dos.
- **Adminer**: sin servicio. Primero tiempo agotado y, desde que el nodo está `NotReady`, 503 porque el Service no tiene ningún Pod listo. Se recupera solo a los **359 s**: Kubernetes espera 300 s (la tolerancia `node.kubernetes.io/unreachable` que se añade por defecto a cada Pod) antes de expulsar los Pods del nodo, y entonces el ReplicaSet crea Adminer en agent-0.
- **PostgreSQL**: sin cortes, porque estaba en server-0. Si hubiera estado en agent-1, no se habría recuperado hasta arrancar el nodo: su volumen `local-path` está atado al nodo donde se creó (prueba 6).
- **Vuelta del nodo**: `k3d node start` y agent-1 está `Ready` en 4 s. Los Pods que quedaron en `Terminating` se limpian cuando el kubelet vuelve a hablar con el servidor. Kubernetes no mueve los Pods de vuelta: siguen donde se recrearon.

**Conclusión**: los servicios con varias réplicas repartidas aguantan la caída de un nodo casi sin cortes. Los de una sola réplica quedan caídos unos 6 minutos con la configuración por defecto.

## 6. Persistencia en tres niveles

Se crea la tabla `envios` con 3 filas y se comprueba si los datos sobreviven a tres situaciones cada vez más destructivas.

```text
$ kubectl -n mini-nortelog exec deploy/postgres -- sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "CREATE TABLE envios (id serial PRIMARY KEY, codigo text NOT NULL, destino text NOT NULL, estado text NOT NULL); INSERT INTO envios (codigo, destino, estado) VALUES ('NL-0001', 'Bilbao', 'en reparto'), ('NL-0002', 'Santander', 'entregado'), ('NL-0003', 'Oviedo', 'en almacén');"'
CREATE TABLE
INSERT 0 3

$ kubectl -n mini-nortelog exec deploy/postgres -- sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "SELECT * FROM envios;"'
 id | codigo  |  destino  |   estado   
----+---------+-----------+------------
  1 | NL-0001 | Bilbao    | en reparto
  2 | NL-0002 | Santander | entregado
  3 | NL-0003 | Oviedo    | en almacén
(3 rows)
```

### a) Borrar el Pod de PostgreSQL

```text
$ kubectl -n mini-nortelog get pods -l app=postgres -o wide
NAME                        READY   STATUS    RESTARTS   AGE   IP          NODE                         NOMINATED NODE   READINESS GATES
postgres-689bf5b4b7-6d262   1/1     Running   0          15m   10.42.1.9   k3d-mini-nortelog-server-0   <none>           <none>

$ kubectl -n mini-nortelog delete pod -l app=postgres
pod "postgres-689bf5b4b7-6d262" deleted from mini-nortelog namespace

$ kubectl -n mini-nortelog get pods -l app=postgres -o wide
NAME                        READY   STATUS    RESTARTS   AGE   IP           NODE                         NOMINATED NODE   READINESS GATES
postgres-689bf5b4b7-tz97z   1/1     Running   0          7s    10.42.1.12   k3d-mini-nortelog-server-0   <none>           <none>

$ kubectl -n mini-nortelog exec deploy/postgres -- sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "SELECT * FROM envios;"'
 id | codigo  |  destino  |   estado   
----+---------+-----------+------------
  1 | NL-0001 | Bilbao    | en reparto
  2 | NL-0002 | Santander | entregado
  3 | NL-0003 | Oviedo    | en almacén
(3 rows)
```

**Resultado: los datos sobreviven.** El Pod es efímero, pero los datos no están en el Pod: están en el PersistentVolume que pide el PVC `postgres-data`. El Pod nuevo monta el mismo volumen y PostgreSQL encuentra sus ficheros.

### b) `make stop` y `make start`

```text
$ make stop
k3d cluster stop mini-nortelog
INFO[0000] Stopping cluster 'mini-nortelog'             
INFO[0007] Stopped cluster 'mini-nortelog'              

$ docker ps -a --filter name=k3d-mini-nortelog --format "table {{.Names}}\t{{.Status}}"
NAMES                        STATUS
k3d-mini-nortelog-serverlb   Exited (137) 4 seconds ago
k3d-mini-nortelog-agent-1    Exited (0) 11 seconds ago
k3d-mini-nortelog-agent-0    Exited (143) 3 seconds ago
k3d-mini-nortelog-server-0   Exited (137) Less than a second ago

$ make start
k3d cluster start mini-nortelog
INFO[0000] Using the k3d-tools node to gather environment information 
INFO[0000] Starting new tools node...                   
INFO[0000] Starting node 'k3d-mini-nortelog-tools'      
INFO[0000] Starting new tools node...                   
INFO[0000] Starting node 'k3d-mini-nortelog-tools'      
INFO[0002] Starting cluster 'mini-nortelog'             
INFO[0002] Starting servers...                          
INFO[0002] Starting node 'k3d-mini-nortelog-server-0'   
INFO[0009] Starting agents...                           
INFO[0010] Starting node 'k3d-mini-nortelog-agent-0'    
INFO[0010] Starting node 'k3d-mini-nortelog-agent-1'    
INFO[0013] Starting helpers...                          
INFO[0013] Starting node 'k3d-mini-nortelog-serverlb'   
INFO[0019] Injecting records for hostAliases (incl. host.k3d.internal) and for 5 network members into CoreDNS configmap... 
INFO[0022] Started cluster 'mini-nortelog'              

$ kubectl -n mini-nortelog get pods -l app=postgres -o wide
NAME                        READY   STATUS    RESTARTS   AGE   IP           NODE                         NOMINATED NODE   READINESS GATES
postgres-689bf5b4b7-zblfh   1/1     Running   0          26s   10.42.1.13   k3d-mini-nortelog-server-0   <none>           <none>

$ kubectl -n mini-nortelog exec deploy/postgres -- sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "SELECT * FROM envios;"'
 id | codigo  |  destino  |   estado   
----+---------+-----------+------------
  1 | NL-0001 | Bilbao    | en reparto
  2 | NL-0002 | Santander | entregado
  3 | NL-0003 | Oviedo    | en almacén
(3 rows)
```

**Resultado: los datos sobreviven.** `k3d cluster stop` para los contenedores de los nodos (`Exited`), pero no los borra. Al arrancar, cada nodo conserva su sistema de ficheros y sus volúmenes de Docker, y con ellos el directorio del PV.

### c) `make destroy` y `make cluster secret deploy`

Se usa `make cluster secret deploy` en vez de `make cluster deploy`: el clúster nuevo no tiene el Secret `postgres-secret`, que nunca está en Git, y sin él PostgreSQL no arranca (`CreateContainerConfigError`).

```text
$ docker volume ls -q | wc -l
21

$ make destroy
k3d cluster delete mini-nortelog
INFO[0000] Deleting cluster 'mini-nortelog'             
INFO[0003] Deleting cluster network 'k3d-mini-nortelog' 
INFO[0003] Deleting 1 attached volumes...               
INFO[0003] Removing cluster details from default kubeconfig... 
INFO[0003] Removing standalone kubeconfig file (if there is one)... 
INFO[0003] Successfully deleted cluster mini-nortelog!  

$ docker volume ls -q | wc -l
8

$ make cluster
k3d cluster create --config k3d/cluster.yaml
INFO[0000] Using config file k3d/cluster.yaml (k3d.io/v1alpha5#simple) 
...
INFO[0019] You can now use it like this:                
kubectl cluster-info

$ make secret
kubectl apply -f k8s/namespace.yaml
namespace/mini-nortelog created
kubectl -n mini-nortelog create secret generic postgres-secret \
  --from-env-file=.env --dry-run=client -o yaml \
  | kubectl label --local -f - -o yaml app=postgres part-of=mini-nortelog \
  | kubectl apply -f -
secret/postgres-secret created

$ make deploy
kubectl apply -k k8s
namespace/mini-nortelog unchanged
configmap/web-html created
service/adminer created
service/envios created
service/postgres created
service/web created
persistentvolumeclaim/postgres-data created
deployment.apps/adminer created
deployment.apps/envios created
deployment.apps/postgres created
deployment.apps/web created
ingress.networking.k8s.io/nortelog created
Waiting for deployment "adminer" rollout to finish: 0 of 1 updated replicas are available...
deployment "adminer" successfully rolled out
Waiting for deployment "envios" rollout to finish: 0 of 3 updated replicas are available...
Waiting for deployment "envios" rollout to finish: 1 of 3 updated replicas are available...
Waiting for deployment "envios" rollout to finish: 2 of 3 updated replicas are available...
deployment "envios" successfully rolled out
Waiting for deployment "postgres" rollout to finish: 0 of 1 updated replicas are available...
deployment "postgres" successfully rolled out
deployment "web" successfully rolled out

$ kubectl -n mini-nortelog exec deploy/postgres -- sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "SELECT * FROM envios;"'
ERROR:  relation "envios" does not exist
LINE 1: SELECT * FROM envios;
                      ^
command terminated with exit code 1

$ kubectl get pv -o custom-columns=NOMBRE:.metadata.name,RECLAMO:.spec.claimRef.name,CREADO:.metadata.creationTimestamp
NOMBRE                                     RECLAMO         CREADO
pvc-f56dff45-64ca-4f55-bb6b-5a54a877f5b8   postgres-data   2026-12-11T10:07:48Z
```

**Resultado: los datos se pierden.** La tabla no existe y el PV es otro (otro nombre y otra fecha de creación).

### Dónde guarda realmente los datos local-path

```text
$ kubectl get pv -o custom-columns=NOMBRE:.metadata.name,RECLAMO:.spec.claimRef.name,STORAGECLASS:.spec.storageClassName,RUTA:.spec.local.path,RUTA_HOSTPATH:.spec.hostPath.path
NOMBRE                                     RECLAMO         STORAGECLASS   RUTA                                                                                                RUTA_HOSTPATH
pvc-48e164dd-ac1a-4989-81fb-b448e0c3737d   postgres-data   local-path     /var/lib/rancher/k3s/storage/pvc-48e164dd-ac1a-4989-81fb-b448e0c3737d_mini-nortelog_postgres-data   <none>

$ kubectl get pv -o jsonpath="{.items[0].spec.nodeAffinity.required.nodeSelectorTerms[0].matchExpressions[0].values[0]}"; echo
k3d-mini-nortelog-server-0

$ docker exec k3d-mini-nortelog-server-0 ls /var/lib/rancher/k3s/storage/
pvc-48e164dd-ac1a-4989-81fb-b448e0c3737d_mini-nortelog_postgres-data

$ docker inspect k3d-mini-nortelog-server-0 --format "{{range .Mounts}}{{.Type}} {{.Source}} -> {{.Destination}}{{println}}{{end}}"
volume /var/lib/docker/volumes/k3d-mini-nortelog-images/_data -> /k3d/images
volume /var/lib/docker/volumes/42ef0545ba90827c43c773a68172509c243dd0f3bc97aa5841fd3ea15666a2fb/_data -> /var/log
volume /var/lib/docker/volumes/30acc32a0616423e0ac355354b849b8d2f68a63fb36a5bd9400d538878597d0d/_data -> /var/lib/cni
volume /var/lib/docker/volumes/85df470768d56765b02ad7a64efd369b836a20cdfb610e061472f383ce526e53/_data -> /var/lib/kubelet
volume /var/lib/docker/volumes/968ea5db36b6296bf714375fb46fc2f3d232c89ec1d900b81b1b6863d6a3f071/_data -> /var/lib/rancher/k3s
```

local-path no usa un disco de red ni una carpeta de WSL: crea un directorio en `/var/lib/rancher/k3s/storage/` **dentro del nodo** donde se programó el Pod (aquí server-0, según el `nodeAffinity` del PV). Como los nodos son contenedores de Docker, esa ruta está en el volumen anónimo de Docker que la imagen de K3s monta en `/var/lib/rancher/k3s`.

Eso explica los tres resultados:

- **Borrar el Pod** no toca el nodo, así que el directorio sigue ahí.
- **stop/start** para y arranca los mismos contenedores con los mismos volúmenes.
- **destroy** borra los contenedores junto con sus volúmenes anónimos (de 21 volúmenes de Docker se pasa a 8), y con ellos los datos.

Para que los datos sobrevivieran a `make destroy` haría falta sacarlos del ciclo de vida del clúster: montar una carpeta de WSL en los nodos (`volumes` en `k3d/cluster.yaml`), usar almacenamiento externo o, mejor, hacer copias con `pg_dump` y restaurarlas.

## 7. Reconstrucción total

Desde el clúster borrado hasta las 3 URLs funcionando, con un solo comando cronometrado con `time`.

```text
$ make destroy
k3d cluster delete mini-nortelog
INFO[0000] Deleting cluster 'mini-nortelog'             
INFO[0003] Deleting cluster network 'k3d-mini-nortelog' 
INFO[0003] Deleting 1 attached volumes...               
INFO[0003] Removing cluster details from default kubeconfig... 
INFO[0003] Removing standalone kubeconfig file (if there is one)... 
INFO[0003] Successfully deleted cluster mini-nortelog!  

$ k3d cluster list
NAME   SERVERS   AGENTS   LOADBALANCER

$ time make cluster secret deploy test
INFO[0021] Cluster 'mini-nortelog' created successfully! 
namespace/mini-nortelog created
secret/postgres-secret created
configmap/web-html created
service/adminer created
service/envios created
service/postgres created
service/web created
persistentvolumeclaim/postgres-data created
deployment.apps/adminer created
deployment.apps/envios created
deployment.apps/postgres created
deployment.apps/web created
ingress.networking.k8s.io/nortelog created
deployment "adminer" successfully rolled out
deployment "envios" successfully rolled out
deployment "postgres" successfully rolled out
deployment "web" successfully rolled out
OK    http://web.nortelog.localhost:8080/ (200)
OK    http://envios.nortelog.localhost:8080/ (200)
OK    http://adminer.nortelog.localhost:8080/ (200)
real	0m49.822s
user	0m1.781s
sys	0m0.943s

$ kubectl get nodes
NAME                         STATUS   ROLES           AGE   VERSION
k3d-mini-nortelog-agent-0    Ready    <none>          37s   v1.36.7+k3s1
k3d-mini-nortelog-agent-1    Ready    <none>          37s   v1.36.7+k3s1
k3d-mini-nortelog-server-0   Ready    control-plane   41s   v1.36.7+k3s1

$ kubectl -n mini-nortelog get pods -o wide
NAME                        READY   STATUS    RESTARTS   AGE   IP          NODE                         NOMINATED NODE   READINESS GATES
adminer-77cdbfb5df-h279h    1/1     Running   0          27s   10.42.2.4   k3d-mini-nortelog-server-0   <none>           <none>
envios-78d7f5f749-447nv     1/1     Running   0          27s   10.42.1.4   k3d-mini-nortelog-agent-1    <none>           <none>
envios-78d7f5f749-5n6sr     1/1     Running   0          27s   10.42.2.5   k3d-mini-nortelog-server-0   <none>           <none>
envios-78d7f5f749-s727m     1/1     Running   0          27s   10.42.0.3   k3d-mini-nortelog-agent-0    <none>           <none>
postgres-689bf5b4b7-cqbxw   1/1     Running   0          27s   10.42.2.9   k3d-mini-nortelog-server-0   <none>           <none>
web-6f9db46494-vpfng        1/1     Running   0          27s   10.42.1.5   k3d-mini-nortelog-agent-1    <none>           <none>
web-6f9db46494-zhwrj        1/1     Running   0          27s   10.42.2.6   k3d-mini-nortelog-server-0   <none>           <none>
```

**Resultado**: **49,8 s** desde que no existe el clúster hasta que `make test` confirma las 3 URLs: unos 21 s para crear el clúster y el resto para desplegar y esperar los Pods. Las imágenes ya estaban en la caché de Docker del equipo. En un equipo nuevo hay que sumar la descarga de las imágenes, que ocupan unos 1,1 GB en disco entre K3s, k3d y los 4 servicios. En la pipeline de GitHub Actions, el trabajo `desplegar` completo (instalar herramientas, crear clúster, importar imágenes, desplegar, probar y borrar) tarda entre 1 y 1,5 minutos.
