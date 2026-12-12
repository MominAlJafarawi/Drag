# Drag

اسحب ملف، واضغط زر، بتطلع عجلة أدوات.

| الزر | العجلة |
|---|---|
| ⇧ Shift | تحويل (صور، فيديو، صوت، PDF، مستندات، أوفيس، أيقونات) |
| ⌘ Cmd | أدوات (ضغط، مقاس، شيل الخلفية، OCR، ترجمة ريلز، قص، تقسيم، ترتيب PDF…) |
| ⌃ Ctrl | أفعال (Float، نسخ، نقل، AirDrop، zip، فك الضغط) |

- الملف الأصلي ما بيتغيّر أبداً. الناتج بينحفظ جنبه بالاسم حسب دليل الملفات.
- بيشتغل لحاله لما يفتح الجهاز.

## البناء

```bash
./build.sh            # يبني، يفحص، ويركّب على /Applications
./build.sh --no-install
./test.sh             # الفحص الكامل
DRAG_APPTEST=1 ./test.sh   # كمان فحص Keynote
```

## اللي بيحتاجه

- `brew install ffmpeg webp whisper-cpp ghostscript`
- موديل Whisper: `~/Library/Application Support/Drag/Models/ggml-large-v3-turbo-q5_0.bin`
- Keynote وNumbers وPages لتحويلات أوفيس (أول مرة بيطلب إذن الأتمتة).

البيانات: `~/Library/Application Support/Drag` · السجل: `~/Library/Logs/Drag.log`
