# 배포 서명

대시보드 빌드는 기존 `smctl.exe`와 설정된 KeyAlias를 사용한다. 서명 도구에 타임스탬프가 설정되어 있어야 한다. 인증서나 비밀키를 저장소에 추가하지 않는다.

- LENS는 보호 빌드와 난독화 후 [배포 서명 대상](README.md)에 있는 본체 5종과 AI DLL 7종만 서명한다. 두 GPU 폴더에 동일한 DLL이 있으면 서명본을 재사용한다. ZIP 안의 각 파일을 검증한 뒤 최신 publish를 교체한다.
- 유효한 외부 서명은 보존한다. 지정된 경로 밖의 미서명 파일은 그대로 포함한다. 손상되거나 신뢰할 수 없는 기존 서명은 덮어쓰지 않고 실패 처리한다.
- 자체 파일과 이번에 서명한 파일은 타임스탬프도 필수다. 실제 인증서 신뢰 판정은 Get-AuthenticodeSignature의 Valid를 사용한다.
- Installer: 제거 프로그램 빌드 → 서명/검증 → 서명된 파일의 경로와 해시 확인 → 설치 프로그램에 내장하여 빌드 → 설치 프로그램 서명/검증 → 두 파일 재검증 → publish 교체.
- Installer 직접 실행도 `scripts/publish.ps1 -KeyAlias <별칭> -SigningScriptPath <대시보드의 signing.ps1 절대경로>`가 필요하다. 미서명 게시 경로는 제공하지 않는다.
- 기존 미서명 LensUnInstaller.exe는 LENS 빌드에서 거부한다. 처음 적용할 때 Installer를 먼저 빌드한 후 LENS를 빌드한다.
- 서명/타임스탬프/해시 검증 실패 시 최신 배포본 교체 전에 실패한다. 인증서 검증 기록은 LENS manifest/package.json, Installer signing-verification.json에 남는다.

자동 테스트는 실제 스크립트를 실행하되 외부 빌드와 인증서 서명 호출을 대체한다. 실제 인증서로 서명한 산출물과 Smart App Control 켜기 PC의 설치·실행·분석·보고서·제거 검증은 별도로 수행해야 한다. 서명 검증 성공을 실제 PC 실행 검증으로 표시하지 않는다.
