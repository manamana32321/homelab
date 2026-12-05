# Factorio 서버를 j2 Orca 봇이 관리

2026-12-06 · 상태: 승인됨 (2026-12-06)

## 왜

Factorio 헤드리스 서버([#513](https://github.com/manamana32321/homelab/pull/513), [k8s/factorio](../../../k8s/factorio/README.md))를 사람이 kubectl 로 만지지 않고, j2(json-server-2)에 띄운 Orca 봇에게 말로 시킨다. 주인은 Orca 모바일로 밖에서도 시킨다. 웹 UI 는 두지 않는다.

## 주인이 정한 것

- 봇은 j2 의 Orca 에 띄운다. 조작은 Orca 모바일 (Slack 아님).
- 봇이 할 수 있는 일: 전부 — 콘솔 명령, 끄기/켜기, 설정·모드, 세이브 되돌리기·새 맵.
- 방식: Git PR + 좁은 kubectl 권한 (아래 방법 1).
- 웹 UI 없음.

## 방법 비교

| | 방법 | 판단 |
|---|---|---|
| 1 | 설정은 Git PR, 실시간 조작은 `factorio` 네임스페이스 전용 계정 | **선택.** Git 이 원본인 구조 유지, 새 코드 없음 |
| 2 | 클러스터 안에 관리 API 를 따로 띄우고 봇은 HTTP 만 | 권한 경계는 가장 깔끔하나 새 코드를 짜고 유지해야 함. 서버 하나에 과함 |
| 3 | RCON 만 LAN 에 열기 | 끄기/켜기·세이브 되돌리기 불가 → "전부"를 못 채움 |

## 무엇을 만드나

아래는 주인이 고른 방법 1 을 에이전트가 풀어 쓴 것. **에이전트 판단** 표시는 주인이 말한 적 없는 부분.

### 1. 봇 전용 계정 `ai-agent` (네임스페이스 `factorio`)

`k8s/factorio/manifests/rbac.yaml` — ServiceAccount + Role + RoleBinding + 만료 없는 토큰 Secret.

| 리소스 | 동작 | 쓰임 |
|---|---|---|
| `pods` | get, list, watch | 상태 확인, 내려갈 때까지 기다리기 |
| `pods/log` | get | 로그 |
| `pods/exec` | get, create | 콘솔 명령(`rcon`), 세이브 목록·표시 파일 쓰기 |
| `deployments` | get, list, watch | 상태 확인 |
| `deployments/scale` | get, update, patch | 끄기/켜기, 다시 띄우기 |
| `events` | get, list | 안 뜰 때 원인 확인 |

파드 삭제 권한은 주지 않는다 (2026-12-06 리뷰 반영): 파드를 직접 지우면 옛 서버가 저장을 끝내기 전에 새 파드가 떠서 세이브가 꼬인다. 다시 띄우기는 끄고 → 내려간 것을 확인하고 → 켠다.

j2 에는 이 토큰으로 만든 kubeconfig 를 `~/.kube/config-factorio-bot` 에 둔다 (토큰은 클러스터가 만든 값이라 Git 에 없음 — 꺼내는 명령을 README 에 적는다).

**한계 (숨기지 않음):** 봇은 j2 에서 `json` 사용자로 돈다. 그 사용자는 이미 전체 관리자 kubeconfig(`~/.kube/config-json`)와 주인 GitHub 로그인을 갖고 있다. 그래서 이 계정은 넘을 수 없는 벽이 아니라 **실수 방지용 난간**이다. 진짜 벽을 원하면 봇을 별도 OS 사용자로 돌려야 하고, 그건 이 작업 범위 밖.

### 2. 콘솔 명령

이미지에 `rcon` 이 들어 있다 (확인함: `kubectl -n factorio exec deploy/factorio -- rcon /players` → `Players (0):`). 비밀번호를 봇에게 따로 주지 않는다. RCON 포트는 지금처럼 클러스터 안에만.

### 3. 끄기/켜기 — 즉시 (**에이전트 판단**)

`kubectl scale deploy/factorio --replicas=0|1`. ArgoCD Application 에 `ignoreDifferences`(`/spec/replicas`) + `RespectIgnoreDifferences=true` 를 넣어 되돌리지 않게 한다. 켜짐/꺼짐은 설정이 아니라 상태로 본다.

- 얻는 것: 몇 초 만에 반영. 잃는 것: 지금 켜져 있는지는 Git 이 아니라 클러스터가 답한다.
- 대안: 지금처럼 `replicas` PR. 매번 몇 분.
- 꺼 두면 `EndpointDown` 경보가 뜬다 (기존 동작). 이번에 안 건드림.

### 4. 설정·모드·관리자 목록·버전 — PR

봇이 j2 의 homelab 체크아웃에서 워크트리를 따고 `k8s/factorio/**` 를 고쳐 PR 을 올린다. 모드·관리자 목록처럼 아직 없는 파일은 처음 요청받을 때 봇이 그 PR 에서 만든다 (미리 만들지 않음).

**에이전트 판단:** `k8s/factorio/**` 만 건드린 PR 은 봇이 스스로 합친다. 그 밖을 건드리거나 자기 권한(`rbac.yaml`)·새 종류의 리소스를 건드리면 올리기만 하고 주인에게 알린다. 모바일에서 "모드 넣어줘" 한마디로 끝나게 하려는 것. 이 규칙은 봇 지침일 뿐 GitHub 가 막아 주지는 않는다 (위 "한계"와 같은 이유).

모드를 받으려면 factorio.com 사용자명·토큰이 필요하다 (지금 `server-settings.json` 은 비어 있음). 처음 모드를 넣을 때 주인이 값을 주면 SealedSecret 으로 넣는다 — 그때 일.

### 5. 세이브 되돌리기·새 맵

서버는 뜰 때 가장 최근에 바뀐 세이브를 읽는다. 꺼질 때 스스로 저장하므로 "원하는 세이브를 건드려 놓고 재시작"은 믿을 수 없다. 그래서 뜨기 직전에 도는 initContainer 가 표시 파일을 처리한다.

- 봇: `/factorio/saves/.restore` 에 한 줄을 쓰고 서버를 껐다 켠다 (scale 0 → 내려감 확인 → 1).
- initContainer: 파일이 있으면
  - 세이브 이름 → 그 파일을 `touch` (가장 최근이 됨) → 서버가 그걸 읽음
  - `NEW` → `saves/*.zip` 을 `saves-archive/<시각>/` 로 옮김 → 서버가 새 맵을 만듦
  - 처리 후 표시 파일 삭제. 이름이 없는 파일이면 아무것도 안 하고 표시만 지움
- 봇은 세이브를 **지우지 않는다**. 옮기기만.

### 6. 세이브 스냅샷 (**에이전트 제안 — 빼도 됨**)

지금 백업이 없다. Longhorn `RecurringJob`(snapshot, 하루 1번, 7개 보관)을 `factorio-data` PVC 에 건다. 같은 디스크 안의 스냅샷이라 디스크가 죽으면 같이 죽는다 — 봇·사람 실수를 되돌리는 용도. 클러스터 밖 백업은 이번 범위 아님.

### 7. 봇이 읽는 설명서

[k8s/factorio/README.md](../../../k8s/factorio/README.md) 의 "운영" 절을 봇도 그대로 따라 할 수 있게 고쳐 쓴다 (명령 그대로, 위 1~6 반영). 설명서는 여기 한 곳에만 둔다. 봇의 `SOUL.md` 에는 "이 파일을 읽고 따른다, kubectl 은 `KUBECONFIG=~/.kube/config-factorio-bot` 로만" 정도만 적는다.

## 주인이 할 일

- Orca 에서 j2 에 봇 만들기 (명령줄로는 못 만듦). 만든 뒤 `SOUL.md` 내용은 에이전트가 넣는다.
- Orca 모바일 ↔ j2 연결. 이미 j2 에 봇 2개(`클러스터 관리자`, `용수설비`)가 있어 되어 있다고 가정. 밖에서는 Tailscale 을 켜면 `192.168.0.46:6768` 에 닿는다.

## 안 하는 것

- 웹 UI, RCON 을 LAN·인터넷에 열기
- 봇을 별도 OS 사용자로 가두기
- 클러스터 밖 백업, 지표 수집, Discord 연동
- Helm 차트로 바꾸기

## 다 됐는지 확인

j2 에서 `KUBECONFIG=~/.kube/config-factorio-bot` 로:

1. `rcon /players` 응답이 온다
2. `scale --replicas=0` 후 3분 넘게 꺼진 채로 있다 (ArgoCD 가 안 되돌림), `--replicas=1` 로 다시 뜬다
3. 옛 세이브 이름을 표시 파일에 쓰고 껐다 켜면 로그에 그 세이브를 읽었다고 나온다
4. `NEW` 를 쓰고 껐다 켜면 새 맵이 생기고 옛 세이브는 `saves-archive/` 에 있다
5. `kubectl -n argocd get app` 은 거부된다 (권한이 `factorio` 안으로 한정됨)
6. 봇에게 모바일로 "팩토리오 서버 꺼줘 / 켜줘 / 접속자 알려줘" → 된다
