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
- 맵 생성 설정(`map-gen-settings.json`)은 첫 기동 때 이미지 예시 파일로 만들어진 뒤 PVC 에 남는다. 새 맵은 아래 "새 맵" 참고

## 운영

```bash
export KUBECONFIG=~/.kube/config-json

# 로그
kubectl -n factorio logs deploy/factorio -f

# 끄기/켜기 — git 의 replicas 를 바꿔 PR (selfHeal 이 kubectl scale 을 되돌림)

# 세이브 내려받기
kubectl -n factorio cp $(kubectl -n factorio get pod -l app.kubernetes.io/name=factorio -o name | cut -d/ -f2):/factorio/saves ./factorio-saves
```

- **RCON**: 포트 27015 (ClusterIP `factorio-rcon`), 비밀번호는 이미지가 처음 만든 `/factorio/config/rconpw`
- **관리자**: `server-adminlist.json` 없음 → 게임 안에서 `/c` 명령은 막혀 있다. 필요하면 factorio 사용자명을 넣은 adminlist 를 추가
- **새 맵**: 파드 끄고 PVC 의 `saves/` 를 비우면 다음 기동 때 `_autosave1` 로 새로 만든다
- **모니터링**: blackbox `tcp_connect` 로 RCON 포트를 본다 ([alloy-gateway values](../observability/alloy-gateway/values.yaml)). 서버를 일부러 끄면 `EndpointDown` 경보가 뜬다
- **백업**: 없음. 세이브는 Retain PVC 에만 있다
