import json
import os
import sys
from pathlib import Path

EMAIL_BACKEND = 'accounts.resend_backend.ResendEmailBackend'
RESEND_API_KEY = os.environ.get('RESEND_API_KEY', '')
DEFAULT_FROM_EMAIL = os.environ.get('DEFAULT_FROM_EMAIL', 'onboarding@resend.dev')

BASE_DIR = Path(__file__).resolve().parent.parent
DEBUG = os.environ.get('DJANGO_DEBUG', 'true').lower() == 'true'
SECRET_KEY = os.environ.get('DJANGO_SECRET_KEY', 'local-development-only-change-before-deployment')
if not DEBUG and SECRET_KEY == 'local-development-only-change-before-deployment':
    raise RuntimeError('Set DJANGO_SECRET_KEY for deployment.')
default_hosts = os.environ.get('KOYEB_PUBLIC_DOMAIN', 'localhost,127.0.0.1,10.0.2.2,testserver')
if os.environ.get('RENDER_EXTERNAL_HOSTNAME'):
    default_hosts += ',' + os.environ['RENDER_EXTERNAL_HOSTNAME']
ALLOWED_HOSTS = [host.strip() for host in os.environ.get('DJANGO_ALLOWED_HOSTS', default_hosts).split(',') if host.strip()]
CORS_ORIGIN = os.environ.get('CORS_ORIGIN', 'http://localhost:3000')
CORS_ALLOWED_ORIGINS = [origin.strip() for origin in os.environ.get('CORS_ALLOWED_ORIGINS', CORS_ORIGIN).split(',') if origin.strip()]
INSTALLED_APPS = ['django.contrib.auth', 'django.contrib.contenttypes', 'accounts','events']
MIDDLEWARE = ['django.middleware.security.SecurityMiddleware', 'accounts.middleware.CorsMiddleware', 'django.middleware.common.CommonMiddleware']
ROOT_URLCONF = 'config.urls'
WSGI_APPLICATION = 'config.wsgi.application'
from .database import database_settings
DATABASES = {'default': database_settings(BASE_DIR)}
AUTH_USER_MODEL = 'accounts.User'
AUTH_PASSWORD_VALIDATORS = [
    {'NAME': 'django.contrib.auth.password_validation.UserAttributeSimilarityValidator'},
    {'NAME': 'django.contrib.auth.password_validation.MinimumLengthValidator'},
    {'NAME': 'django.contrib.auth.password_validation.CommonPasswordValidator'},
    {'NAME': 'django.contrib.auth.password_validation.NumericPasswordValidator'},
]
LANGUAGE_CODE = 'mn'
TIME_ZONE = 'Asia/Ulaanbaatar'
USE_I18N = True
USE_TZ = True
DEFAULT_AUTO_FIELD = 'django.db.models.BigAutoField'
DATA_UPLOAD_MAX_MEMORY_SIZE = 10 * 1024 * 1024  # ЗАССАН: 16KB байсныг 10MB болгов
MEDIA_URL = '/media/'                           # ШИНЭ
MEDIA_ROOT = BASE_DIR / 'media'                 # ШИНЭ
SECURE_CONTENT_TYPE_NOSNIFF = True
# ШИНЭ: Supabase Auth-ийн тохиргоо.
# supabase.local.json, email.local.json эсвэл орчны хувьсагчаас уншина.
# Зөвхөн project URL болон publishable (anon) key нь нууц биш; JWT_SECRET
# тохируулбал HS256 төрлийн хуучин төслүүдийг мөн дэмжинэ.
_supabase_path = BASE_DIR / 'supabase.local.json'
_supabase_config = (
    json.loads(_supabase_path.read_text(encoding='utf-8-sig'))
    if _supabase_path.exists() else {}
)


def supabase_setting(name, default=''):
    if name in os.environ:
        return os.environ[name]
    if name in _supabase_config:
        return _supabase_config[name]
    return default


email_config_path = BASE_DIR / 'email.local.json'
email_config = json.loads(email_config_path.read_text(encoding='utf-8')) if email_config_path.exists() else {}


def email_setting(name, default=''):
    return os.environ.get(name, email_config.get(name, default))

# ШИНЭ: Windows-ийн консол анхдагчаар cp1252 кодчилолтой тул кирилл үсэгтэй
# захиаг хэвлэхэд UnicodeEncodeError өгч, бүртгэл 503 алдаанд унадаг байсан.
# Консолын урсгалыг UTF-8 болгож энэ асуудлыг үндсээр нь арилгана.
for _stream in (sys.stdout, sys.stderr):
    if _stream is not None and hasattr(_stream, 'reconfigure'):
        try:
            _stream.reconfigure(encoding='utf-8', errors='replace')
        except (ValueError, OSError):
            pass

EMAIL_BACKEND = email_setting(
    'EMAIL_BACKEND',
    'django.core.mail.backends.console.EmailBackend' if DEBUG
    else 'accounts.resend_backend.ResendEmailBackend',
)
# ШИНЭ: filebased backend сонгосон үед захиа энэ хавтсанд файл болж хадгална.
EMAIL_FILE_PATH = email_setting('EMAIL_FILE_PATH', str(BASE_DIR / 'sent_emails'))

# ШИНЭ: локал хөгжүүлэлтэд имэйл илгээж чадаагүй нь бүртгэлийг унагаахгүй.
# Жинхэнэ backend ажиллахгүй бол (Resend үнэгүй багц өөр хаяг руу илгээхгүй,
# SMTP сүлжээнд хаагдсан г.м.) баталгаажуулах код консол дээр хэвлэгдэнэ.
if DEBUG and EMAIL_BACKEND != 'accounts.dev_email.FallbackEmailBackend':
    PRIMARY_EMAIL_BACKEND = EMAIL_BACKEND
    EMAIL_BACKEND = 'accounts.dev_email.FallbackEmailBackend'
EMAIL_HOST = email_setting('EMAIL_HOST', 'localhost')
EMAIL_PORT = int(email_setting('EMAIL_PORT', '587'))
EMAIL_HOST_USER = email_setting('EMAIL_HOST_USER')
EMAIL_HOST_PASSWORD = email_setting('EMAIL_HOST_PASSWORD')
if EMAIL_HOST == 'smtp.gmail.com':
    EMAIL_HOST_PASSWORD = ''.join(EMAIL_HOST_PASSWORD.split())
EMAIL_USE_TLS = str(email_setting('EMAIL_USE_TLS', 'true')).lower() == 'true'
EMAIL_TIMEOUT = 10
RESEND_API_KEY = email_setting('RESEND_API_KEY')
GMAIL_CLIENT_ID = email_setting('GMAIL_CLIENT_ID')
GMAIL_CLIENT_SECRET = email_setting('GMAIL_CLIENT_SECRET')
GMAIL_REFRESH_TOKEN = email_setting('GMAIL_REFRESH_TOKEN')
DEFAULT_FROM_EMAIL = email_setting('DEFAULT_FROM_EMAIL', 'onboarding@resend.dev')

# ШИНЭ: Supabase утгыг орчны хувьсагч, supabase.local.json, email.local.json
# гурвуулангаас нь хайна. Түлхүүрийн нэрийг том/жижиг үсэг, доогуур зураас
# харгалзахгүйгээр тааруулна (SUPABASE_URL = supabase_project_url г.м.).
def _supabase_lookup(*names, accept=None):
    # Нэрсийг өгсөн дарааллаар нь шалгана: эхний нэр хамгийн өндөр эрэмбэтэй.
    sources = [os.environ, _supabase_config, email_config]
    for name in names:
        target = name.replace('_', '').lower()
        for source in sources:
            for key, value in source.items():
                if key.replace('_', '').lower() != target:
                    continue
                text = str(value).strip()
                if text and (accept is None or accept(text)):
                    return text
    return ''


SUPABASE_URL = _supabase_lookup(
    'SUPABASE_PROJECT_URL', 'SUPABASE_URL', 'SUPABASE',
    accept=lambda v: v.startswith('http'),
).rstrip('/')

# Клиент талын түлхүүр: шинэ хэлбэр (sb_publishable_…) эсвэл JWT (eyJ…).
# 'sbp_…' нь Supabase-ийн personal access token — энд ашиглахгүй.
SUPABASE_PUBLISHABLE_KEY = _supabase_lookup(
    'SUPABASE_PUBLISHABLE_KEY', 'SUPABASE_ANON_KEY', 'SUPABASE_KEY',
    'SUPABASE', 'SUPABASE_TOKEN',
    accept=lambda v: v.startswith(('sb_publishable', 'eyJ')),
)

SUPABASE_JWT_SECRET = _supabase_lookup('SUPABASE_JWT_SECRET')
# Supabase идэвхтэй эсэх: URL байвал JWT-ээр нэвтрэхийг зөвшөөрнө.
SUPABASE_ENABLED = bool(SUPABASE_URL)
