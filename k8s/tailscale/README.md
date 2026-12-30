# Tailscale subnet router

홈랩 LAN(`192.168.0.0/24`)을 tailnet 에 광고해서, 외부 네트워크에서 kubectl·공유기
관리페이지·LAN 상의 모든 호스트에 도달할 수 있게 한다.

## 구성

| 대상 | 위치 | 방식 |
|------|------|------|
| 정책 파일 (tagOwners, autoApprovers) | [`tailscale/`](../../tailscale/) | Terraform (수동 apply) |
| Operator + CRD | [`argocd/applications/infra/tailscale.yaml`](../argocd/applications/infra/tailscale.yaml) | ArgoCD (Helm) |
| Connector (subnet router) | [`manifests/connector.yaml`](manifests/connector.yaml) | ArgoCD |
| OAuth 자격증명 | `manifests/sealed-secret.yaml` | SealedSecret |

Operator 는 `tag:k8s-operator` 로 자기 자신을 등록하고, Connector 가 만드는 subnet
router 파드는 `tag:k8s` 로 등록된다. 광고된 라우트는 정책 파일의 `autoApprovers` 가
자동 승인하므로 콘솔 클릭이 필요 없다.

## 부트스트랩 (최초 1회)

OAuth client 발급만 콘솔에서 해야 한다 — API 자격증명 자체를 API 로 만들 수 없기 때문.
나머지는 전부 코드로 관리된다.

### 1. 태그 선언

Terraform 이 정책 파일을 소유하므로, OAuth client 발급 전에 태그가 존재해야 한다.
[Access controls](https://console.tailscale.com/admin/acls/file) 에서 `tagOwners` 에
`tag:k8s-operator` 와 `tag:k8s` 를 먼저 추가한다. (이후 `terraform apply` 가 이 내용을
포함한 정책 전체를 소유한다.)

### 2. OAuth client 2개 발급

[Trust credentials](https://console.tailscale.com/admin/settings/trust-credentials) 에서
`Credential` > `OAuth` 로 발급한다. 용도를 분리해 최소권한을 유지한다 — operator 용만
클러스터에 상주하므로 노출면이 다르다.

| 용도 | scope | 태그 |
|------|-------|------|
| Terraform (정책 파일 관리) | `policy_file` write, `devices:posture_attributes` write, `devices:core` read | - |
| Operator (디바이스·키 관리) | `devices:core` write, `auth_keys` write, `services` write | `tag:k8s-operator` |

`policy_file` 은 단독으로 쓸 수 없다 — `devices:posture_attributes` 와 `devices:core:read` 가
함께 필요하다. 태그 선택란은 `devices:core` **write** 에만 나타난다.

secret 은 생성 직후 한 번만 보여준다. 창을 닫으면 다시 못 본다.

### 3. Terraform 자격증명을 `.envrc.local` 에 저장

```bash
export TF_VAR_tailscale_oauth_client_id="..."
export TF_VAR_tailscale_oauth_client_secret="..."
```

tailnet 은 `"-"` 가 기본값이라 따로 지정하지 않는다 — OAuth client 가 속한 tailnet 으로
해석된다.

### 4. 정책 파일 apply

```bash
cd tailscale
terraform init
terraform plan
terraform apply
```

`tailscale_acl` 은 policy file 전체를 소유한다. [`acl.tf`](../../tailscale/acl.tf) 의
`local.policy` 는 owner·태그 기기 전체 허용, 초대한 사람용 그룹별 grant, `ssh` check,
`tagOwners`, `autoApprovers` 로 이뤄진 정책 전체다.
정책을 콘솔에서 바꾸고 싶으면 여기를 고쳐야 한다 — 콘솔 수정은 다음 apply 에서 되돌아간다.

### 5. Operator 자격증명 봉인

VPN/클러스터 접근 없이 봉인 가능하다 (공개키가 레포에 있음).

```bash
kubectl create secret generic operator-oauth \
  --namespace tailscale \
  --from-literal=client_id='<operator OAuth client ID>' \
  --from-literal=client_secret='<operator OAuth client secret>' \
  --dry-run=client -o yaml \
| kubeseal --format yaml --cert k8s/sealed-secrets/cert.pem \
> k8s/tailscale/manifests/sealed-secret.yaml
```

커밋 후 push 하면 ArgoCD 가 sync 한다.

## 클라이언트 설정

라우트는 자동으로 받지 않는다. 각 기기에서 한 번 켜야 한다.

```bash
sudo tailscale up --accept-routes
```

Windows/macOS 는 트레이 메뉴의 "Use Tailscale subnets" 를 켠다.

## 검증

```bash
tailscale status | grep homelab-subnet-router
kubectl --context json get nodes
```

## k8s API server proxy (다른 사람에게 kubectl 열어 주기)

초대한 사람은 홈랩 LAN 을 못 보고, operator 안에서 도는 API server proxy 로만
kubectl 을 쓴다. 인증서를 나눠 주지 않는다 — tailnet 로그인이 곧 k8s 신원이다.

```
노트북 ─tailnet─▶ tailscale-operator (tag:k8s-operator, tcp:443)
                   │ Impersonate-User:  <tailnet 로그인>   (예: nhjbest22@github)
                   │ Impersonate-Group: <grant 의 groups> (예: amang-dev)
                   ▼
              kube-apiserver ─ 그 User/Group 의 RBAC 만 본다
```

| 정하는 것 | 위치 |
|---|---|
| 누가 들어오나, 어느 k8s 그룹으로 처리되나 | [`tailscale/acl.tf`](../../tailscale/acl.tf) 의 `groups`·`grants` |
| 그 그룹이 무엇을 할 수 있나 | 각 레포의 RoleBinding (`amang-dev` → [skku-amang/main](https://github.com/skku-amang/main) `infra/`) |
| proxy 켜기 | [`argocd/applications/infra/tailscale.yaml`](../argocd/applications/infra/tailscale.yaml) `apiServerProxyConfig.mode: "true"` (auth 모드) |

- `noauth` 모드는 신원 없이 operator 권한으로 통과시키므로 쓰지 않는다.
- operator 의 `impersonate` 권한은 차트 기본값이라 모든 user·group 이 대상이다.
  grant 의 `groups` 에 `system:masters` 같은 관리자 그룹을 넣지 않는다.
- in-process 모드라 operator 파드와 수명을 같이 한다 (1 replica). 처음 요청 때 TLS 인증서를
  발급하느라 한 번 느릴 수 있다.

### 사람 추가

1. Tailscale 콘솔 Users 에서 초대 링크 발급 → 전달 (GitHub 계정은 메일 초대가 안 된다)
2. `acl.tf` 의 그룹에 로그인 이름 추가 (GitHub 로그인은 `<아이디>@github`) → `terraform apply`
3. 받는 사람: Tailscale 로그인 후
   ```bash
   tailscale configure kubeconfig tailscale-operator
   kubectl auth whoami
   ```

빼는 것은 역순: 그룹에서 지우고 apply, 콘솔에서 사용자 제거.

## 되돌리기

```bash
kubectl delete -k k8s/tailscale/manifests   # 또는 ArgoCD Application 삭제
cd tailscale && terraform destroy           # 정책 파일 원복
```

OAuth client 는 콘솔에서 직접 폐기한다.
