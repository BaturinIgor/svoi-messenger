#!/bin/bash
# Проверка на эмуляторе. Снимки экрана и журнал уходят в ветку phone.
mkdir -p shots
flutter test integration_test/phone_test.dart -d emulator-5554 > shots/test.txt 2>&1 &
TEST=$!
N=0
while kill -0 $TEST 2>/dev/null; do
  sleep 4
  adb shell pidof com.baturinigor.svoi >/dev/null 2>&1 || continue
  N=$((N + 1))
  adb exec-out screencap -p > "shots/$(printf %02d $N).png"
done
wait $TEST
CODE=$?
adb logcat -d -t 400 '*:E' > shots/logcat.txt
df -h / >> shots/test.txt
tail -40 shots/test.txt
exit $CODE
