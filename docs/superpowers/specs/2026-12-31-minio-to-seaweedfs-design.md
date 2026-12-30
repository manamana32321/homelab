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
| Kustomize 직접 작성 | 파드 1개라 매니페스트가 짧음 | 업그레이드 때 실행 옵션 변경을 직접 확인 |
| **공식 Helm 차트 `allInOne` (선택)** | 템플릿을 upstream이 관리, 버전만 올려 업그레이드 | 기본값을 여러 개 덮어써야 함 |
| seaweedfs-operator | 클러스터 정의를 CR 하나로 관리 | 파드 3개에 컨트롤러·CRD 추가, 아직 0.2.x |

## 구성

차트 `seaweedfs/seaweedfs` 4.59.0. ApplicationSet multi-source: 차트 + `k8s/seaweedfs/values.yaml` + `k8s/seaweedfs/overlays/{production,staging,essentia}`(ingress, S3 설정 Secret, 백업).

values에서 정할 것:

| 항목 | 값 | 이유 |
|---|---|---|
| `allInOne.enabled`, `allInOne.s3.enabled` + `enableAuth` | true | 파드 1개 |
| `master`·`volume`·`filer`·`s3`의 `enabled` | false | 분리 배포 안 함 |
| `allInOne.data` | PVC 5Gi `longhorn-ssd` | |
| `allInOne.nodeSelector` | amd64 | |
| `allInOne.resources` | 지금 MinIO 수준에서 시작 | 차트 기본 요청이 메모리 1Gi |
| `global.seaweedfs.createClusterRole` | false | 안 쓰는 파드 권한. 3번 설치하면 이름도 겹침 |
| `networkPolicy.enabled` + `extraIngress` | true, traefik·백업 Job에 8333만 | 기본 정책은 같은 release 파드만 허용 |

- 키: `allInOne.s3.existingConfigSecret`의 설정 JSON이 `${VAR}`를 쓰고, `allInOne.extraEnvironmentVars`(`{secretKeyRef: …}`)가 기존 시크릿에서 값을 넣음. JSON에는 비밀이 없어 평문으로 Git에 둠. 다시 seal하지 않음
  - amang: `minio-s3-credentials` (`S3_ACCESS_KEY`, `S3_SECRET_KEY`)
  - essentia: `essentia-api-secrets` (`MINIO_ACCESS_KEY`, `MINIO_SECRET_KEY`)
- 차트가 SFTP를 꺼도 `seaweedfs-sftp-secret`을 렌더마다 새 랜덤값으로 만듦 → ArgoCD `ignoreDifferences` + `RespectIgnoreDifferences=true`
- Service: `seaweedfs-all-in-one:8333`
- CORS: `-s3.allowedOrigins`를 각 환경의 웹 주소로 제한
- 관리 콘솔 ingress는 만들지 않음

로컬 컨테이너(4.59)에서 확인: `${VAR}` 키 로딩, 버킷 정책 공개 읽기, 로그인 없는 쓰기·목록 거부.

## 이전 순서

| PR | 내용 | 통과 조건 |
|---|---|---|
| 1 | 콘솔 ingress 3개 삭제 (노출 먼저 줄임) | 콘솔 주소 404 |
| 2 | SeaweedFS를 MinIO 옆에 배포 (ingress 변경 없음) | staging에서 아래 검증 전부 통과 |
| - | `rclone copy` MinIO → SeaweedFS | `rclone check` 차이 0 |
| 3 | staging 전환: ingress backend 교체 | staging 웹 업로드·재생 |
| 4 | prod·essentia 전환: ingress, 백업 CronJob 주소, essentia ConfigMap | 업로드·재생, 백업 1회 성공 |
| 5 | Tenant, `minio-operator`, zombie-reaper, CRD 제거 | ArgoCD Healthy |

검증 (PR 2): 버킷 정책 적용, 로그인 없는 path-style 읽기, 로그인 없는 쓰기·목록 거부, presigned PUT(길이 서명 포함), 브라우저 CORS, 멀티파트 업로드, NetworkPolicy(S3 외 포트 차단).

## 주의

- **백업 CronJob 주소는 복사 검증 뒤에만 바꿈.** `rclone sync`라 빈 저장소를 가리키면 AWS 백업이 지워짐
- 전환 직후 `rclone copy`를 한 번 더 실행해 그 사이 업로드분을 옮김
- 되돌리기: 전환 PR revert. 전환 뒤 올라온 파일은 MinIO로 역복사
- 옛 PVC는 `Retain`이라 남음. 2주 뒤 문제 없으면 삭제
- essentia는 현재 오브젝트 0개. 앱이 쓰므로 유지
