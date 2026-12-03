# SIRIUS Build Dashboard

LENS 및 LENS Installer의 로컬 빌드·개발 기록 관리 도구입니다. 제품 저장소와 별도로 관리합니다.

LENS 배포 ZIP의 `SiriusLens/` 폴더에는 앱과 함께 연결된 Installer 저장소의 `publish/LensUnInstaller.exe`가 포함됩니다. 해당 파일이 없거나 비어 있으면 LENS 빌드를 중단하므로 Installer를 먼저 빌드하세요. 언인스톨러는 패키지 파일 해시 목록과 ZIP 필수 파일 검증에도 포함됩니다.

처음 내려받은 PC에서는 `scripts/build-dashboard/settings.example.json`을 같은 폴더의 `settings.json`으로 복사한 뒤 실제 저장소 경로와 Notion 연결 정보를 입력하세요. Node.js, Git 및 Windows PowerShell이 필요합니다. 개인 설정과 작업 로그는 Git에 포함하지 않습니다.

- 실행: `Open Build Dashboard.cmd`
- 접속: http://127.0.0.1:4178/
- 설정: `scripts/build-dashboard/settings.json`의 `lensPath`, `installerPath`, `lensArchivePath`
- 작업 기록: 이 저장소의 `artifacts/dashboard` (Git 제외)
- 로그인 자동 실행: `scripts/start-build-dashboard.ps1 -RegisterStartup -NoBrowser`
- 서버 재시작: `scripts/start-build-dashboard.ps1 -Restart -NoBrowser`
- 상세 사용법: [대시보드 설명](scripts/build-dashboard/README.md)

기록 안의 과거 로그·요청문에는 이전 저장 경로가 남을 수 있습니다. 이는 과거 실행 당시의 정보입니다.
LENS 최신 배포본은 LENS 저장소의 `publish`, 인스톨러 최신 배포본은 인스톨러 저장소의 `publish`에 유지합니다.

## 계정과 기록 편집

- 버전 업그레이드는 LENS와 Installer 모두 **GPT-6 Astra / Medium**으로 고정 실행합니다. 상단 Model / Reasoning 선택과 무관하며, 해당 작업의 Notion 재시도도 같은 설정을 사용합니다. 커밋 + Notion은 상단에서 선택한 모델과 추론 수준을 그대로 사용합니다.
- LENS 버전 업그레이드 완료 시 Notion 제품 버전 페이지에 확인된 작업 담당자(기존 담당자 유지), 개발 진행률 100%, 파란색 체크 인증 아이콘(`icons/verified_blue`)을 설정하고 재조회로 확인합니다. 버전 작업의 Notion 재시도에도 적용하며, 배포 일자·릴리즈 상태는 변경하지 않습니다. Installer는 기존 LENS 버전 연결만 유지합니다.
- 버전 업그레이드의 커밋·Notion 검증 후 서버가 해당 커밋에 `vX.Y.Z` 로컬 주석 태그를 생성·확인합니다. 재시도도 원래 커밋을 사용하며, 동일 태그가 다른 커밋에 있으면 덮어쓰지 않고 중단합니다. 일반 커밋은 태그 없이 작업 브랜치만, 버전 업그레이드는 해당 브랜치와 태그만 검증·Notion 완료 후 자동 푸시합니다. 빌드는 푸시하지 않습니다. 실패 시 로컬 결과를 보존하고 원격 푸시만 재시도합니다.
- 성공한 버전 업그레이드는 배포 기록에도 제품·버전·커밋 날짜·참조 커밋으로 자동 추가됩니다. 동일 제품·버전은 중복 표시하지 않고 기존 기록 수정 내용을 보존합니다. 자동 기록은 실제 배포 완료를 의미하지 않습니다.
- LENS 중간 빌드는 제품 저장소의 `artifacts/build-work`에서 수행하고 종료 후 정리합니다. 보호 빌드 후보는 패키징까지 유지한 뒤 정리하며 매핑·검증 결과는 보존합니다. C드라이브 최종 `publish`와 D드라이브 배포 아카이브는 유지됩니다.

- 제품명 옆 연결 아이콘에서 로컬 Git 저장소를 선택합니다. 폴더 선택 또는 전체 경로 입력 후 `폴더 검사` → `연결 저장` 순서입니다.
- 저장소 루트·커밋·제품별 프로젝트 파일·게시 스크립트·버전 정보를 검사합니다. 연결만으로 빌드나 커밋을 실행하지 않습니다. 선택한 저장소의 스크립트를 신뢰할 수 있어야 합니다.
- 연결 경로는 `scripts/build-dashboard/settings.json`에 저장하며 즉시 빌드·Git 상태·버전 조회에 적용합니다. 작업/로그인 중에는 연결을 변경할 수 없습니다.
- 기존 작업의 경로는 유지합니다. 이전 저장소에서 수행한 작업의 Notion 재시도는 해당 원본 저장소를 다시 연결한 뒤 실행하세요.

- 상단 Codex 메뉴에서 CLI 로그인 계정, 남은 사용량 비율과 초기화 시간을 조회합니다. 조회는 모델을 실행하지 않으며 1분간 캐시합니다. 정확한 잔여 토큰 개수를 뜻하지 않습니다.
- 계정 변경은 공식 로그인 링크에서 직접 완료합니다. 같은 인증 저장소를 사용하는 CLI/도구에도 영향을 줄 수 있습니다. 작업 중에는 변경할 수 없으며 로그인 중에는 새 작업을 시작하지 않습니다.
- 로컬 빌드는 Codex 사용량과 무관합니다. 조회 실패 시 사용량을 0으로 간주하지 않습니다.
- 배포 기록의 `현재 버전`은 제품 소스에 설정된 버전과 일치한다는 뜻입니다. 빌드 기록은 제품별 최근 성공 빌드에만 태그를 표시하고, 그 빌드가 현재 소스 버전과 같을 때 `현재 버전`도 표시합니다. 배포 완료 여부를 뜻하지 않습니다.
- 배포 기록은 버전 높은 순/낮은 순, 빌드 기록은 실행 날짜 최신 순/오래된 순으로 정렬할 수 있습니다. 오른쪽 연필 아이콘으로 제목·설명을 수정합니다.
- `수정`에서는 제목·설명만 변경합니다. 버전, 커밋, 원본 로그, 파일 경로와 Notion은 변경하지 않습니다.
- 수정 내용은 `artifacts/dashboard/record-edits.json`에 별도로 보존되어 재시작 후에도 유지됩니다. 이 파일도 작업 기록과 함께 백업하세요.


## 서버 재시작 방법

```PowerShell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Users\backend\Desktop\Code\VS\SIRIUS_BuildDashboard\scripts\start-build-dashboard.ps1" -Restart
```

### Notion 버전 연결

커밋 + Notion은 현재 LENS 버전의 다음 패치 베타에 업무를 연결합니다. 인스톨러 업무도 같은 LENS 베타에 연결합니다.
LENS 버전 업그레이드는 선택 버전을 정식으로 확정하고 다음 패치 베타를 생성합니다. 정식은 파란색, 베타는 노란색, 과거 버전은 회색 verified 페이지 아이콘으로 구분합니다. 배포일자는 변경하지 않습니다.
Git 태그는 버전 업그레이드의 검증된 커밋에만 생성하며 베타 페이지 생성으로 Git 태그를 만들지 않습니다. 실패한 작업의 Notion 재연결은 저장된 버전을 유지합니다. 기존 정책으로 시작한 작업의 재시도는 기존 연결 버전을 유지합니다.

## 버전 기록 제목·설명

버전 업그레이드와 해당 작업 재시도는 검증한 커밋 범위와 해당 버전의 변경 이력에서 사용자용 한국어 대표 제목·설명을 작성합니다. 진행 상황 요약이나 버전 변경 커밋명을 대신 표시하지 않습니다. 제목·설명이 누락되면 성공 처리하지 않으며 재시도할 수 있습니다. 이미 편집된 기록은 재시도 시 보존합니다. 기록에는 실제 배포 완료가 아니라는 안내를 유지합니다.

Git·Notion·자동 푸시 운영 기준: [GIT_NOTION_WORKFLOW.md](GIT_NOTION_WORKFLOW.md)
