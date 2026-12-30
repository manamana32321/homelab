locals {
  policy = {
    groups = {
      # AMANG 개발자. k8s API server proxy 로만 들어오고 홈랩 LAN 은 못 본다.
      # 권한은 k8s RBAC 의 Group "amang-dev" 바인딩이 정한다 (skku-amang/main infra/).
      "group:amang-dev" = ["nhjbest22@github"]
    }

    grants = [
      {
        # 소유자는 뭐든지 가능
        src = ["autogroup:owner", "autogroup:tagged"]
        dst = ["*"]
        ip  = ["*"]
      },
      {
        src = ["group:amang-dev"]
        dst = ["tag:k8s-operator"]
        ip  = ["tcp:443"]
      },
      {
        # proxy 가 이 그룹으로 impersonate 한다.
        # owner 는 개발자 권한을 직접 확인하는 테스트용 — proxy 확인 끝나면 뺀다.
        src = ["group:amang-dev", "autogroup:owner"]
        dst = ["tag:k8s-operator"]
        app = {
          "tailscale.com/cap/kubernetes" = [
            { impersonate = { groups = ["amang-dev"] } },
          ]
        }
      },
    ]

    ssh = [
      {
        action = "check"
        src    = ["autogroup:member"]
        dst    = ["autogroup:self"]
        users  = ["autogroup:nonroot", "root"]
      },
    ]

    # k8s operator 가 쓰는 태그.
    #   tag:k8s-operator = operator 파드 자신
    #   tag:k8s          = operator 가 만들어내는 proxy 파드 (= subnet router)
    # operator 가 tag:k8s 의 owner 여야 proxy 디바이스를 대신 등록할 수 있다.
    tagOwners = {
      "tag:k8s-operator" = []
      "tag:k8s"          = ["tag:k8s-operator"]
    }

    # subnet router 가 광고하는 홈랩 LAN 을 자동 승인한다.
    # 이게 없으면 Connector 가 라우트를 광고해도 콘솔에서 수동 승인하기 전까지
    # pending 상태로 멈춰서 홈랩에 도달하지 못한다.
    autoApprovers = {
      routes = {
        (var.homelab_subnet) = ["tag:k8s"]
      }
    }
  }
}

resource "tailscale_acl" "homelab" {
  acl = jsonencode(local.policy)

  overwrite_existing_content = true
}
