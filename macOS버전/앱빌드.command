#!/bin/zsh
# 검증을 통과하면 build/Vitract.app을 새로 만들고 실행합니다. 결과는 build/build.log에 남습니다.
cd "$(dirname "$0")" || exit 1
export PATH="/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
mkdir -p build
if pgrep -x Vitract >/dev/null; then
  echo "Vitract가 실행 중입니다. 앱을 종료한 뒤 다시 실행해 주세요." | tee build/build.log
  exit 1
fi
{
  echo "1/2 기능 검증 중…" && python3 Tests/run_tests.py &&
  echo "2/2 앱 빌드 중…" && python3 build_app.py &&
  echo "완료: 새 Vitract를 실행합니다." && open build/Vitract.app ||
  echo "실패: 위 오류 내용은 build/build.log에도 저장되었습니다."
} 2>&1 | tee build/build.log
