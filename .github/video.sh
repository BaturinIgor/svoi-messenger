#!/bin/bash
mkdir -p out
flutter build apk --debug --target-platform android-x64 -t tool/video_main.dart > out/build.log 2>&1 || { tail -30 out/build.log; exit 1; }
A=com.baturinigor.svoi
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb shell monkey -p $A -c android.intent.category.LAUNCHER 1
for i in $(seq 1 60); do
  sleep 3
  adb shell run-as $A cat cache/log.txt > out/test.txt 2>/dev/null
  adb exec-out screencap -p > "out/s$i.png"
  grep -q 'КОНЕЦ' out/test.txt && break
done
adb logcat -d | grep -iE 'flutter|exoplayer|AndroidRuntime' | tail -200 > out/console.txt
grep ВИДЕО out/test.txt
