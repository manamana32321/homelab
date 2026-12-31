# AGENTS.md

## YAML

- 블록 스타일로 쓴다. 인라인 map `{a: b}` 금지 (빈 `{}` 는 허용). CI `yaml lint` 가 검사한다
- 인라인 리스트는 짧은 것만 허용 (예: `verbs: ["get", "list"]`)
- Helm values 에는 차트 기본값과 다른 값만 적는다
