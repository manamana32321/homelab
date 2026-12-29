# Tailscale 정책 파일(ACL) 을 Terraform 이 소유한다.
#
# tailscale_acl 리소스는 ACL 섹션만이 아니라 policy file 전체를 덮어쓴다.
# tagOwners / autoApprovers 전용 속성이 없어서 정책 전체를 여기에 선언한다.
# 콘솔에서 직접 수정하면 다음 apply 에서 되돌아간다 (의도된 동작).
locals {
  policy = {
    # 다른 사람을 tailnet 에 초대하므로 "누구나 → 전부" 는 쓰지 않는다.
    # owner 와 태그 기기(operator·subnet router)는 예전 그대로 전부 허용하고,
    # 초대한 사람은 그룹별로 필요한 곳만 연다.
    groups = {
      # AMANG 개발자. k8s API server proxy 로만 들어오고 홈랩 LAN 은 못 본다.
      # 권한은 k8s RBAC 의 Group "amang-dev" 바인딩이 정한다 (skku-amang/main infra/).
      "group:amang-dev" = ["nhjbest22@github"]
    }

    grants = [
      {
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
        # proxy 가 이 그룹으로 impersonate 한다. owner 도 넣어 개발자에게
        # 보이는 권한을 직접 확인할 수 있게 한다 (owner 의 관리자 접근은 subnet router 경유).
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

  # local.policy 가 정책 전체다. 콘솔에서 바꾼 내용은 apply 때 덮어쓴다.
  overwrite_existing_content = true
}
