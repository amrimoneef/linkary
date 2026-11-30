# دليل توثيق API تحديثات نظام المودم (Laravel Backend Developer Guide)

**المشروع:** تطبيق SAM4G / Linkary Mobile  
**النطاقات المعتمدة في التطبيق:**  
- الإنتاج: `https://sam4g.com`
- الاختبار: `https://test.sam4g.com`

---

## 1. نظرة عامة
يقوم تطبيق الموبايل بفحص توفر تحديثات نظام المودم (`.bin`) بشكل متوازٍ عبر `sam4g.com` و`test.sam4g.com` بناءً على:
- إصدار نظام الأندرويد الفعلي في هاتف المستخدم (`android_version` و`android_sdk`).
- إصدار سوفتوير المودم الحالي (`modem_version`) وطراز المودم (`modem_model` / `modem_sn`).

جميع الطلبات الصادرة من التطبيق إلى مسارات `/api/agent/modem-firmware/*` موقعة رقمياً باستخدام **HMAC-SHA256** لمنع الوصول غير المصرح به أو استهلاك الباندويث من خارج التطبيق.

---

## 2. ترويسات الحماية والتحقق (HMAC-SHA256)

يرسل التطبيق الترويسات التالية مع كل طلب (`/check` و`/download/{release}`):

| الترويسة (Header) | الوصف | مثال |
| :--- | :--- | :--- |
| `User-Agent` | اسم التطبيق وإصداره | `Settings-App/1.0.4` |
| `X-App-Package` | معرف الحزمة الرسمي للتطبيق | `com.sam4g.app_settings` |
| `X-Timestamp` | الطابع الزمني بالثواني (Unix Timestamp) | `1795708200` |
| `X-Request-Nonce` | معرف فريد لكل طلب لمنع Replay Attacks | `1795708200123456_482910` |
| `X-App-Signature` | توقيع HMAC-SHA256 | `e3b0c44298fc...` |
| `Accept` | صيغة الرد المطلوبة | `application/json` أو `application/octet-stream` |

### آلية حساب التوقيع في السيرفر:
1. **المفتاح السري المشترك (Secret Salt):**
   ```text
   linkary_mobile_firmware_secure_salt_2026
   ```
   *(يُفضل تخزينه في `.env` مثل `MODEM_FIRMWARE_HMAC_SECRET`)*
2. **سلسلة التوقيع (Signature Payload):**
   ```text
   {$timestamp}:{$nonce}:/{$request->path()}
   ```
   > **ملاحظة مهمة في Laravel:** `$request->path()` لا يبدأ بشرطة مائلة `/`, بينما التطبيق يوقع باستخدام `uri.path` الذي يبدأ بـ `/` (مثل `/api/agent/modem-firmware/check` أو `/api/agent/modem-firmware/download/1`).  
   > لذلك يجب استخدام `'/' . ltrim($request->path(), '/')` عند حساب التوقيع في Laravel.
3. **الخوارزمية:** `hash_hmac('sha256', $payload, $secret)` والمقارنة عبر `hash_equals(...)`.
4. **صلاحية الوقت ومنع التكرار (Replay Prevention):**
   - رفض الطلب إذا كان `abs(time() - (int) $timestamp) > 300` (أكثر من 5 دقائق).
   - رفض الطلب إذا كان `$nonce` مستخدماً مسبقاً خلال آخر 5 دقائق (عبر `Cache::add("fw_nonce:{$nonce}", 1, 300)`).

---

## 3. كود Laravel Middleware المقترح

```php
<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Cache;
use Symfony\Component\HttpFoundation\Response;

class VerifyModemFirmwareSignature
{
    public function handle(Request $request, Closure $next): Response
    {
        $timestamp = $request->header('X-Timestamp');
        $nonce     = $request->header('X-Request-Nonce');
        $signature = $request->header('X-App-Signature');
        $package   = $request->header('X-App-Package');

        if (!$timestamp || !$nonce || !$signature || $package !== 'com.sam4g.app_settings') {
            return response()->json([
                'success' => false,
                'message' => 'غير مصرح: بيانات التوثيق ناقصة.',
            ], 401);
        }

        if (!ctype_digit((string) $timestamp) || abs(time() - (int) $timestamp) > 300) {
            return response()->json([
                'success' => false,
                'message' => 'غير مصرح: انتهت صلاحية الطلب الزمنية.',
            ], 401);
        }

        // منع إعادة استخدام نفس الـ Nonce (Replay Attack)
        if (!Cache::add("modem_fw_nonce:{$nonce}", true, 310)) {
            return response()->json([
                'success' => false,
                'message' => 'غير مصرح: طلب مكرر.',
            ], 401);
        }

        $secret  = config('services.modem_firmware.hmac_secret', 'linkary_mobile_firmware_secure_salt_2026');
        $path    = '/' . ltrim($request->path(), '/');
        $payload = "{$timestamp}:{$nonce}:{$path}";
        $expected = hash_hmac('sha256', $payload, $secret);

        if (!hash_equals($expected, (string) $signature)) {
            return response()->json([
                'success' => false,
                'message' => 'غير مصرح: فشل التحقق الأمني من التوقيع الرقمي.',
            ], 401);
        }

        return $next($request);
    }
}
```

---

## 4. تحديد معدل الطلبات (Rate Limiting)

يُنصح بتعريف Rate Limiters مخصصة في `AppServiceProvider::boot()` (أو `RouteServiceProvider`):

```php
use Illuminate\Cache\RateLimiting\Limit;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\RateLimiter;

RateLimiter::for('modem-firmware-check', function (Request $request) {
    return Limit::perMinute(30)->by($request->ip());
});

RateLimiter::for('modem-firmware-download', function (Request $request) {
    // السماح بعدد طلبات كافٍ لدعم الاستئناف الجزئي (HTTP Range 206) وتعدد المحاولات
    return Limit::perHour(120)->by($request->ip());
});
```

وربطها بالمسارات في `routes/api.php`:

```php
Route::prefix('agent/modem-firmware')
    ->middleware([VerifyModemFirmwareSignature::class])
    ->group(function () {
        Route::get('/check', [ModemFirmwareController::class, 'check'])
            ->middleware('throttle:modem-firmware-check')
            ->name('api.modem-firmware.check');

        Route::get('/download/{release}', [ModemFirmwareController::class, 'download'])
            ->middleware('throttle:modem-firmware-download')
            ->name('api.modem-firmware.download');
    });
```

*(التطبيق مبرمج للتعامل مع رموز `401` و`429` برسائل عربية واضحة للمستخدم).*

---

## 5. مواصفات نقاط النهاية (Endpoints)

### أ) فحص التحديث
`GET /api/agent/modem-firmware/check`

**Query Parameters:**
- `android_version` (string): مثال `17`
- `android_sdk` (int): مثال `37`
- `modem_version` (string, required): مثال `Mobile.Router.B15`
- `modem_hw_version` (string, optional): مثال `Mobile.Router.H02`
- `modem_model` (string, optional): مثال `M56`
- `modem_sn` (string, optional): مثال `M561025610009192`
- `modem_imei` (string, optional): رقم الـ IMEI المكون من 15 رقماً، مثال `861234567890123`
- `app_version` (string, optional): مثال `1.0.4+13`

**الاستجابة عند توفر تحديث (`200 OK`):**
```json
{
  "success": true,
  "update_available": true,
  "data": {
    "release_id": 1,
    "title": "تحديث مهم لتوافق أندرويد 17",
    "message": "تم إصدار تحديث جديد لنظام المودم لتحسين الاستقرار والتوافق مع أندرويد 17.",
    "target_android_version": "17",
    "min_android_sdk": 37,
    "max_android_sdk": 37,
    "modem_model": "M56",
    "target_modem_version": "Mobile.Router.B19",
    "current_modem_version": "Mobile.Router.B15",
    "download_url": "/api/agent/modem-firmware/download/1",
    "file_name": "firmware_b19.bin",
    "file_size": 16441344,
    "file_sha256": "64-hex-chars-sha256",
    "is_mandatory": false,
    "remind_after_hours": 24
  }
}
```
> **ملاحظة:** يمكن إرجاع `download_url` كرابط كامل (`https://...`) أو مسار نسبي (`/api/agent/modem-firmware/download/1`) وسيقوم التطبيق بتحويله تلقائياً لنفس نطاق السيرفر الذي أرجع التحديث.

**الاستجابة عند عدم توفر تحديث (`200 OK`):**
```json
{
  "success": true,
  "update_available": false,
  "data": null
}
```

### ب) تنزيل ملف التحديث
`GET /api/agent/modem-firmware/download/{release}`

لضمان سرعة التنزيل ودعم الاستئناف عند انقطاع الاتصال (`HTTP Range / 206 Partial Content`) بدون إعادة تنزيل الملف من البداية:
- **ممنوع** استخدام `Storage::download()` أو البث اليدوي في PHP لأنها قد تمنع `Range` أو تُبقي الاتصال مغلقاً عند منتصف الملف.
- استخدم **`response()->file($fullPath, $headers)`** لأن Laravel/Symfony `BinaryFileResponse` يدعم `Accept-Ranges: bytes` تلقائياً:

```php
$fullPath = Storage::disk('local')->path($release->file_path);

return response()->file($fullPath, [
    'Content-Type' => 'application/octet-stream',
    'Content-Disposition' => 'attachment; filename="' . basename($release->file_name) . '"',
    'Accept-Ranges' => 'bytes',
    'Cache-Control' => 'private, no-store, no-transform',
    'X-Accel-Buffering' => 'no',
]);
```

- على مستوى **Nginx** لمسار التحميل، يُنصح بتعطيل الضغط والـ buffering لضمان ثبات `Content-Length` وسرعة الاستجابة:
  - `gzip off;`
  - `proxy_buffering off;` (إذا كان هناك Reverse Proxy أو Varnish)
- يُرسل السيرفر `file_size` و`file_sha256` في `/check` ويقوم التطبيق بتنزيل الملف لمرة واحدة فقط وتخزينه محلياً مع التحقق من البصمة الرقمية `SHA-256` قبل الرفع للمودم.

### ج) تقارير حالة التحديث (Telemetry)
`POST /api/agent/modem-firmware/report`

يرسل التطبيق التقرير بنفس ترويسات `HMAC-SHA256` مع التوقيع على المسار فقط (`{timestamp}:{nonce}:/api/agent/modem-firmware/report`):
- الحقول الإلزامية: `release_id`, `status` (`started` | `downloaded` | `flashed_success` | `failed`)
- الحقول الاختيارية: `modem_imei` (15 رقماً)، `modem_sn`، `modem_model`، `from_version`، `to_version`، `android_version`، `android_sdk`، `app_version`، `duration_seconds`، وعند `failed`: `error_code`, `error_message`
- الاستجابة (`201 Created`): `{"success": true, "data": {"log_id": 1, "release_id": 1, "status": "flashed_success"}}`
