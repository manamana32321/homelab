# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository Overview

개인 홈랩 인프라 관리 레포지토리. Cloudflare DNS 및 K3s 클러스터를 선언적으로 관리합니다.

- **도메인**: json-server.win
- **DNS/CDN**: Cloudflare (Terraform으로 관리)
- **클러스터**: K3s + ArgoCD GitOps

## Architecture

```
homelab/
├── cloudflare/              # Terraform - Cloudflare DNS 관리
│   ├── versions.tf          # Provider 및 S3 backend 설정
│   ├── variables.tf         # 변수 정의 (sensitive 포함)
│   ├── dns.tf               # Zone 및 DNS 레코드
│   ├── waf.tf               # WAF custom rules (KR 외 차단 + 예외)
│   └── outputs.tf           # Zone ID 등 출력
├── k8s/                     # Kubernetes manifests (ArgoCD GitOps)
│   ├── argocd/
│   │   └── applications/
│   │       ├── infra/           # cert-manager, external-secrets, reflector
│   │       └── observability/   # prometheus, grafana, loki, tempo
│   ├── cloudflare-credentials/  # SealedSecret - Cloudflare API Token
│   ├── cert-manager/            # Let's Encrypt DNS01 (Cloudflare)
│   ├── external-secrets/        # AWS Secrets Manager 연동 (옵션)
│   ├── reflector/               # Secret 복제 설정
│   ├── dashboard/               # Kubernetes Dashboard
│   └── observability/           # 모니터링 스택 (Alloy, Prometheus, Loki, Tempo)
├── betterstack/             # Terraform - Better Stack Uptime (외부 probe)
│   ├── versions.tf
│   ├── variables.tf
│   └── monitors.tf              # argocd.json-server.win monitor (Coral 후신)
├── github/                  # Terraform - GitHub repo webhook (ArgoCD push 알림)
│   ├── versions.tf
│   ├── variables.tf
│   └── webhooks.tf              # homelab, skku-amang/main → argocd /api/webhook
├── grafana/                 # Terraform - Grafana 커뮤니티 대시보드·폴더·플레이리스트
│   ├── versions.tf
│   ├── variables.tf
│   ├── dashboards.tf            # gnetId/URL 로 받아 바꿀 값만 덮어씀 (JSON 저장 안 함)
│   ├── playlists.tf             # j2 키오스크 순환 대시보드
│   └── outputs.tf
├── .envrc                   # 공개 환경변수 (TF_VAR_*)
└── .envrc.local             # 민감한 credentials (gitignored)
```

### CD 파이프라인

| 대상 | 방식 | 트리거 |
|------|------|--------|
| `k8s/` | ArgoCD GitOps (자동 sync) | Git push → GitHub webhook 즉시 refresh (폴링 30분은 안전망) |
| `cloudflare/` | 수동 `terraform apply` | - |
| `betterstack/` | 수동 `terraform apply` | - |
| `github/` | 수동 `terraform apply` | - |
| `grafana/` | 수동 `terraform apply` | - |

## Cloudflare/Terraform

### Setup
```bash
# 환경변수 로드
direnv allow

# 초기화 (S3 backend)
cd cloudflare && terraform init

# 변경사항 확인
terraform plan

# 적용
terraform apply
```

### Environment Variables
**.envrc** (committed):
- `TF_VAR_cloudflare_account_id` - Cloudflare 계정 ID
- `TF_VAR_zone_name` - 도메인 (json-server.win)
- `AWS_PROFILE` - `homelab` (state backend 접근, `~/.aws/credentials`)

**.envrc.local** (gitignored):
- `TF_VAR_cloudflare_api_token` - API 토큰 (Zone:DNS:Edit 권한)
- `TF_VAR_default_ip` - 기본 A 레코드 IP

### Notes
- Cloudflare Email Routing 레코드 (MX route1/2/3, dkim_cf2024)는 Cloudflare가 관리하므로 Terraform에서 제외
- Terraform state는 S3 버킷 `homelab-tfstate-361769566809` (ap-northeast-2). 디렉토리별로 key 분리 (`cloudflare/`, `aws/`, `betterstack/`, `github/`, `grafana/`, `tailscale/`)

## Kubernetes (k8s/)

### GitOps with ArgoCD
- 모든 앱은 `k8s/argocd/applications/`에 Application CR로 정의
- Helm 차트는 multi-source 패턴 사용 (chart + values ref)

### 스토리지 클래스 규칙

| StorageClass | 대상 | 용도 |
|---|---|---|
| `longhorn-ssd` (xfs) | server-1 + server-2 SSD | DB/stateful 앱, Prometheus, Loki |
| `local-path-hdd-samsung` | server-1 Samsung 640GB | 텔레메트리 (Tempo, Grafana) |
| hostPath `/mnt/hdd-seagate-1t` | server-1 Seagate 1TB | 미디어 (Immich, Seafile) |

- raspi-1: PV 배치 최후순위 (SD카드, IO 느림)
- 새 PV 추가 시 위 분류에 따라 적절한 StorageClass 선택

### Secret Management
- **SealedSecret**: 암호화된 시크릿을 Git에 저장 (`kubeseal`)
- **Reflector**: `cloudflare-credentials` namespace에서 다른 namespace로 복제
- **External Secrets** (옵션): AWS Secrets Manager → K8s Secret 동기화

#### SealedSecret 생성 방법
공개키(cert)가 `k8s/sealed-secrets/cert.pem`에 저장되어 있으므로 **VPN/클러스터 접근 없이도** seal 가능:

```bash
# 단일 값 seal (raw)
echo -n "MY_SECRET_VALUE" | kubeseal --raw \
  --cert k8s/sealed-secrets/cert.pem \
  --name <secret-name> --namespace <namespace> \
  --scope strict

# Secret 파일 전체 seal
kubeseal --format yaml \
  --cert k8s/sealed-secrets/cert.pem \
  < secret.yaml > sealed-secret.yaml
```

> **주의**: cert는 30일마다 로테이션됨. 새로 seal할 때 cert가 오래됐다면 VPN 연결 후 재발급:
> ```bash
> kubeseal --fetch-cert \
>   --controller-name=sealed-secrets-controller \
>   --controller-namespace=kube-system \
>   > k8s/sealed-secrets/cert.pem
> ```

### Observability Stack
```
App (OTLP) → alloy-gateway → Prometheus (메트릭)
                            → Loki (로그)
                            → Tempo (트레이스)
노드 로그·메트릭 → alloy-node → Loki / Prometheus
                               → Grafana (대시보드)
```

### 주요 URL
| 서비스 | URL |
|--------|-----|
| ArgoCD | argocd.json-server.win |
| Grafana | grafana.json-server.win |
| Prometheus | (외부 노출 안 함, kubectl port-forward) |
| K8s Dashboard | k8s.json-server.win |
| OTLP (alloy-gateway) | otel.json-server.win |

## Common Commands

```bash
# Terraform
cd cloudflare && terraform plan
cd cloudflare && terraform apply

# Kubernetes
kubectl get applications -n argocd
kubectl get clustersecretstore
kubectl get externalsecret -A

# SealedSecret 생성 (cert 사용, VPN 불필요)
kubeseal --format yaml --cert k8s/sealed-secrets/cert.pem < secret.yaml > sealed-secret.yaml
```

## Conventions

- 환경변수는 `.envrc` (공개) / `.envrc.local` (민감) 분리
- Terraform 변수는 `TF_VAR_` prefix 사용
- sensitive 변수는 `sensitive = true` 명시
- k8s namespace별 리소스 격리
- DNS01 검증은 Cloudflare API Token 사용

### Subdomain Convention

`(service).project.(env).json-server.win`

| 규칙 | 설명 | 예시 |
|------|------|------|
| 독립 서비스 | `service.json-server.win` | `grafana.json-server.win` |
| 프로젝트 웹 (prod) | `project.json-server.win` | `amang.json-server.win` |
| 프로젝트 웹 (staging) | `project.staging.json-server.win` | `amang.staging.json-server.win` |
| 프로젝트 하위 서비스 (prod) | `service.project.json-server.win` | `api.amang.json-server.win` |
| 프로젝트 하위 서비스 (staging) | `service.project.staging.json-server.win` | `api.amang.staging.json-server.win` |

- **DNS**: 프로젝트별 와일드카드 (`*.amang`, `*.amang.staging`) 사용 → `cloudflare/dns.tf`
- **TLS**: 멀티레벨 서브도메인은 Cloudflare 무료 Universal SSL 미지원 → `proxied = false` + cert-manager DNS01
- **네이밍**: 하이픈 구분(`amang-api`) 대신 점 구분(`api.amang`) 사용

@AGENTS.md
