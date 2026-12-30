# MinIO → SeaweedFS 이전 설계

## 왜

- MinIO 커뮤니티판 서버·operator·mc 모두 archived. 2026년 CVE 수정본 없음
- 우리 버전(2025-04-08)은 S3 주소가 인터넷에 열린 채로 서명 우회 취약점에 걸림 (CVE-2026-40344, CVE-2026-41145)

## 목표 / 비목표

- 목표: 앱 코드 수정 없이 교체, 데이터 유실 0, MinIO operator와 zombie-reaper 제거
- 비목표: 복제·고가용성, 관리 콘솔 대체, 여러 앱이 같이 쓰는 저장소

## 방식 선택

| 방식 | 장점 | 단점 |
|---|---|---|
| **namespace마다 1개 (선택)** | 지금 구조와 같음, 앱·환경 격리, 기존 시크릿 재사용 | 파드 3개 |
| 공용 1개 | 파드 1개 | prod·staging 권한이 한 설정에 섞임, 시크릿 재발급 |

제품은 SeaweedFS. Garage는 `PutBucketPolicy`와 path-style 공개 읽기가 없고, Silo는 죽은 operator가 남음.

## 배포 방법 선택

| 방법 | 장점 | 단점 |
|---|---|---|
| **Kustomize 직접 작성 (선택)** | 파드 1개라 매니페스트가 짧음, 지금 `minio-tenants` 구조와 같음 | 업그레이드 때 실행 옵션 변경을 직접 확인 |
| 공식 Helm 차트 `allInOne` | 템플릿을 upstream이 관리 | 설정 항목이 많음, 차트 기본값을 따라가며 확인해야 함 |
| seaweedfs-operator | 클러스터 정의를 CR 하나로 관리 | 파드 3개에 컨트롤러·CRD 추가, 아직 0.2.x |

## 구성

`k8s/seaweedfs/{base,overlays/{production,staging,essentia}}`. Helm·operator 없이 Kustomize.

- StatefulSet 1개: `weed server -filer -s3`, 이미지 `chrislusf/seaweedfs:4.59` 고정
- PVC 5Gi `longhorn-ssd`, `nodeSelector: kubernetes.io/arch=amd64`
- Service `seaweedfs:8333` (S3만)
- **NetworkPolicy: 8333만 허용.** master·filer·volume·gRPC 포트는 인증이 없음
- 키: S3 설정 파일이 `${VAR}`로 기존 시크릿을 참조. 다시 seal하지 않음
  - amang: `minio-s3-credentials` (`S3_ACCESS_KEY`, `S3_SECRET_KEY`)
  - essentia: `essentia-api-secrets` (`MINIO_ACCESS_KEY`, `MINIO_SECRET_KEY`)
- CORS: `-s3.allowedOrigins`를 각 환경의 웹 주소로 제한
- 관리 콘솔 ingress는 만들지 않음

## 이전 순서

| PR | 내용 | 통과 조건 |
|---|---|---|
| 1 | 콘솔 ingress 3개 삭제 (노출 먼저 줄임) | 콘솔 주소 404 |
| 2 | SeaweedFS를 MinIO 옆에 배포 (ingress 변경 없음) | staging에서 아래 검증 전부 통과 |
| - | `rclone copy` MinIO → SeaweedFS | `rclone check` 차이 0 |
| 3 | staging 전환: ingress backend 교체 | staging 웹 업로드·재생 |
| 4 | prod·essentia 전환: ingress, 백업 CronJob 주소, essentia ConfigMap | 업로드·재생, 백업 1회 성공 |
| 5 | Tenant, `minio-operator`, zombie-reaper, CRD 제거 | ArgoCD Healthy |

검증 (PR 2): 버킷 정책 적용, 로그인 없는 path-style 읽기, 로그인 없는 쓰기·목록 거부, presigned PUT(길이 서명 포함), 브라우저 CORS, 멀티파트 업로드, `${VAR}` 키 로딩.

## 주의

- **백업 CronJob 주소는 복사 검증 뒤에만 바꿈.** `rclone sync`라 빈 저장소를 가리키면 AWS 백업이 지워짐
- 전환 직후 `rclone copy`를 한 번 더 실행해 그 사이 업로드분을 옮김
- 되돌리기: 전환 PR revert. 전환 뒤 올라온 파일은 MinIO로 역복사
- 옛 PVC는 `Retain`이라 남음. 2주 뒤 문제 없으면 삭제
- essentia는 현재 오브젝트 0개. 앱이 쓰므로 유지
