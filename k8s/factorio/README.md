# Factorio 헤드리스 서버

게임 기획 참고용 Factorio 서버.

- **이미지**: [factoriotools/factorio](https://github.com/factoriotools/factorio-docker) `2.1.25` (stable, digest 고정) — [deployment.yaml](manifests/deployment.yaml)
- **Space Age**: 켬 (`DLC_SPACE_AGE=true`) — 접속하는 클라이언트도 Space Age 필요
- **ArgoCD**: [k8s/argocd/applications/apps/factorio.yaml](../argocd/applications/apps/factorio.yaml)
- **세이브**: PVC `factorio-data` (longhorn-ssd, Retain) 의 `/factorio/saves`. 10분마다 자동 저장, 5칸 순환

## 접속

인터넷에는 열지 않는다. 공유기 포트포워딩·DNS 없음.

| 어디서 | 주소 |
|---|---|
| 집 LAN | `192.168.0.27:34197` 또는 `192.168.0.46:34197` |
| 밖 (Tailscale) | 위와 같음 — subnet router 가 LAN 대역을 tailnet 에 광고 ([k8s/tailscale](../tailscale/README.md)). Windows 는 트레이에서 "Use Tailscale subnets" 켜기 |

게임 → 멀티플레이 → **주소로 접속** 에 위 주소. k3s ServiceLB 가 두 노드의 34197/UDP 를 모두 바인딩하므로 어느 IP든 된다.

`require_user_verification: true` — factorio.com 계정으로 로그인된 클라이언트만 접속.

## 설정 바꾸기

- 서버 설정: [manifests/server-settings.json](manifests/server-settings.json) 수정 → PR. initContainer 가 기동할 때마다 PVC 로 덮어쓰고, ConfigMap 해시가 바뀌어 파드가 자동으로 다시 뜬다
- 맵 생성 설정(`map-gen-settings.json`)은 첫 기동 때 이미지 예시 파일로 만들어진 뒤 PVC 에 남는다. 새 맵은 아래 "세이브 되돌리기 · 새 맵" 참고

## 운영

사람도 j2 Orca 봇도 이 절을 그대로 따른다. 설계 배경: [docs/superpowers/specs/2026-12-06-factorio-bot-ops-design.md](../../docs/superpowers/specs/2026-12-06-factorio-bot-ops-design.md)

봇 (j2) — `factorio` 네임스페이스 안에서만 되는 계정 `ai-agent`:

```bash
export KUBECONFIG=~/.kube/config-factorio-bot
```

사람은 `~/.kube/config-json` 을 쓰고 아래 명령마다 `-n factorio` 를 붙인다.

| 하려는 일 | 명령 |
|---|---|
| 접속자 보기 | `kubectl exec deploy/factorio -c factorio -- rcon /players` |
| 콘솔 명령 | `kubectl exec deploy/factorio -c factorio -- rcon '<명령>'` — 예: `/server-save <이름>`, `/kick <사용자>`, `/c <Lua>` |
| 로그 | `kubectl logs deploy/factorio -c factorio --tail=100` |
| 끄기 | `kubectl scale deploy/factorio --replicas=0` |
| 켜기 | `kubectl scale deploy/factorio --replicas=1 && kubectl rollout status deploy/factorio --timeout=6m` |
| 다시 띄우기 | 아래 "다시 띄우기" — 파드를 직접 지우지 않는다 |
| 안 뜰 때 | `kubectl get pods` · `kubectl get events --sort-by=.lastTimestamp \| tail -20` · `kubectl logs deploy/factorio -c settings-seed` |
| 세이브 목록 (최신순) | `kubectl exec deploy/factorio -c factorio -- ls -lt /factorio/saves` |
| 설정·모드·관리자·버전 바꾸기 | [manifests/](manifests/) 를 고쳐 PR — 아래 "설정 바꾸기 (PR)" |

끄기/켜기는 git 이 아니라 클러스터 상태다. ArgoCD 는 `replicas` 를 되돌리지 않는다 ([Application](../argocd/applications/apps/factorio.yaml) `ignoreDifferences`). 꺼 둔 채로 설정 PR 이 머지돼도 계속 꺼져 있다.

### 다시 띄우기

```bash
kubectl scale deploy/factorio --replicas=0
kubectl wait --for=delete pod -l app.kubernetes.io/name=factorio --timeout=3m
kubectl scale deploy/factorio --replicas=1
kubectl rollout status deploy/factorio --timeout=6m
```

파드를 직접 지우면(`kubectl delete pod`) 옛 서버가 저장을 끝내기 전에 새 파드가 같이 떠서 세이브가 꼬인다. 반드시 끄고 → 완전히 내려간 것을 확인하고 → 켠다. 봇 계정에는 파드 삭제 권한이 없다.

### 세이브 되돌리기 · 새 맵

서버는 뜰 때 가장 최근에 바뀐 세이브를 읽고, 꺼질 때 스스로 저장한다. 그래서 세이브를 직접 건드리지 않고 **표시 파일**을 남긴 뒤 다시 띄운다. 뜨기 직전에 initContainer([seed.sh](manifests/seed.sh))가 표시를 처리하고 지운다. 서버가 꺼져 있으면 먼저 켠다.

```bash
# 되돌리기 — <이름> 은 세이브 목록의 파일 이름 (.zip 은 있어도 없어도 됨)
kubectl exec deploy/factorio -c factorio -- sh -c 'echo <이름> > /factorio/saves/.restore'
# → 위 "다시 띄우기" 4줄
kubectl logs deploy/factorio -c settings-seed          # "restore: <이름>.zip 을 최신으로 표시"
kubectl logs deploy/factorio -c factorio | grep 'Loading map'   # 그 세이브를 읽었는지

# 새 맵 — 지금 세이브는 /factorio/saves-archive/<UTC 시각>/ 로 옮겨진다
kubectl exec deploy/factorio -c factorio -- sh -c 'echo NEW > /factorio/saves/.restore'
# → 위 "다시 띄우기" 4줄
kubectl logs deploy/factorio -c settings-seed          # "restore: NEW — 세이브 N개를 ... 로 옮김"
kubectl exec deploy/factorio -c factorio -- ls -lt /factorio/saves /factorio/saves-archive
```

- 표시를 쓴 뒤 그만두려면 **표시를 지운다**: `kubectl exec deploy/factorio -c factorio -- rm -f /factorio/saves/.restore`. 남겨 두면 다음에 서버가 뜰 때(설정 PR, 노드 재부팅 포함) 처리된다
- 없는 이름을 쓰면 아무 일도 안 일어나고 평소대로 최신 세이브로 뜬다 (`settings-seed` 로그에 이유가 남는다)
- 보관된 세이브를 다시 쓰려면 **새 이름으로** 복사한 뒤 그 이름으로 되돌리기: `cp -n /factorio/saves-archive/<시각>/<이름>.zip /factorio/saves/<새이름>.zip`. 같은 이름(특히 `_autosave*`)으로 복사하면 지금 돌고 있는 맵을 덮어쓴다
- 맵 생성 설정을 바꿔 새 맵을 만들려면 `/factorio/config/map-gen-settings.json` 을 먼저 고친다 (이 파일은 PVC 에만 있다)

### 설정 바꾸기 (PR)

워크트리 → `feat/` 브랜치 → `k8s/factorio/**` 수정 → PR. 머지되면 ArgoCD 가 반영하고, ConfigMap 이나 Deployment 가 바뀌면 파드가 한 번 다시 뜬다.

- 모드 목록·관리자 목록처럼 아직 없는 파일은 처음 필요할 때 그 PR 에서 만든다 (`seed.sh` 에 복사 한 줄 추가)
- 모드를 내려받으려면 factorio.com 사용자명·토큰이 필요하다 (지금 [server-settings.json](manifests/server-settings.json) 은 비어 있음). 주인에게 값을 받아 SealedSecret 으로 넣는다
- `seed.sh` 를 고치면 `sh k8s/factorio/tests/seed_test.sh` 를 돌린다 (실제와 같은 셸: `SEED_SHELL="busybox sh"`). CI(`k8s validate`)도 같은 테스트를 돌린다

### 봇 규칙

- kubectl 은 `~/.kube/config-factorio-bot` 로만 쓴다. 권한이 모자라면 다른 kubeconfig 로 우회하지 말고 주인에게 알린다
- 끄기·다시 띄우기·되돌리기·새 맵 전에 `rcon /players` 를 본다. 접속자가 있으면 주인에게 먼저 묻는다
- 세이브를 지우지 않는다. 옮기거나 복사만 한다
- `k8s/factorio/**` 만 건드린 PR 은 CI 가 통과하면 스스로 squash 머지한다. 그 밖의 파일을 건드리거나, `manifests/rbac.yaml`(자기 권한)을 고치거나, 새 종류의 리소스를 추가하면 PR 만 올리고 주인에게 알린다
- 일을 시작하기 전에 `git -C ~/homelab-worktrees/main pull` 로 이 문서를 최신으로 맞춘다

### 봇 계정 (`ai-agent`)

[manifests/rbac.yaml](manifests/rbac.yaml) — `factorio` 네임스페이스 안에서 파드·이벤트 보기, 로그, exec, `deployments/scale` 만 된다. 봇은 j2 에서 `json` 사용자로 돌고 그 사용자는 전체 관리자 kubeconfig 도 갖고 있으므로, 이 계정은 넘을 수 없는 벽이 아니라 실수 방지용이다.

토큰은 클러스터가 만든 값이라 git 에 없다. j2 의 kubeconfig 를 다시 만들 때 (j2 에서, 관리자 kubeconfig 로):

```bash
(set -eu; umask 077; export KUBECONFIG=$HOME/.kube/config-json
SERVER=$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')
CA=$(mktemp); kubectl -n factorio get secret ai-agent-token -o jsonpath='{.data.ca\.crt}' | base64 -d > "$CA"
TOKEN=$(kubectl -n factorio get secret ai-agent-token -o jsonpath='{.data.token}' | base64 -d)
K=$HOME/.kube/config-factorio-bot
kubectl --kubeconfig "$K" config set-cluster json --server="$SERVER" --certificate-authority="$CA" --embed-certs=true
kubectl --kubeconfig "$K" config set-credentials ai-agent --token="$TOKEN"
kubectl --kubeconfig "$K" config set-context factorio --cluster=json --user=ai-agent --namespace=factorio
kubectl --kubeconfig "$K" config use-context factorio
rm -f "$CA")
```

토큰을 버리려면 ServiceAccount `ai-agent` 를 지운다 (`kubectl -n factorio delete sa ai-agent`). ArgoCD 가 계정과 토큰을 새로 만든다 → 위 명령을 다시 돌린다. Secret 만 지우면 같은 토큰이 다시 만들어져서 폐기가 안 된다.

### 그 밖

- **RCON**: 포트 27015 (ClusterIP `factorio-rcon`, 클러스터 밖으로 열지 않는다). 비밀번호는 이미지가 처음 만든 `/factorio/config/rconpw` — 이미지 안의 `rcon` 명령이 알아서 읽는다
- **관리자**: `server-adminlist.json` 없음 → 게임 안에서 `/c` 명령은 막혀 있다 (RCON 으로는 된다). 필요하면 factorio 사용자명을 넣은 adminlist 를 PR 로 추가
- **세이브 내려받기** (사람): `kubectl cp <파드>:/factorio/saves ./factorio-saves`
- **모니터링**: blackbox `tcp_connect` 로 RCON 포트를 본다 ([alloy-gateway values](../observability/alloy-gateway/values.yaml)). 서버를 일부러 끄면 `EndpointDown` 경보가 뜬다
- **스냅샷**: Longhorn 이 매일 04:00 KST 에 세이브 볼륨을 찍고 7개를 둔다 ([RecurringJob](../storage/longhorn/manifests/recurring-job-factorio-snapshot.yaml)). 되돌리기는 서버를 끄고(replicas 0) Longhorn UI 에서 볼륨을 maintenance 모드로 붙인 뒤 스냅샷 revert → 떼고 서버를 켠다. 같은 디스크 안이라 디스크 고장은 못 막는다 — 클러스터 밖 백업은 없다
