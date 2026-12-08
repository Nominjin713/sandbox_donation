"""Supabase Auth-ийн JWT-ийг шалгаж, локал хэрэглэгчтэй холбоно.

Supabase нь бүртгэл, нэвтрэлт, имэйл баталгаажуулалт, нууц үг сэргээх, Google
зэрэг OAuth-ийг өөрөө хариуцна. Flutter тал Supabase-ээс access token авч,
Django руу `Authorization: Bearer <token>` гэж илгээнэ.

Энэ модуль тэр token-ийг шалгаад (JWKS эсвэл JWT secret) локал `User` мөртэй
холбоно. Үйл ажиллагаа, сэтгэгдэл, байгууллагын хүсэлт зэрэг бүх өгөгдөл
хэвээрээ Django-д үлдэнэ — зөвхөн хэн болохыг тогтоох хэсэг Supabase руу шилжинэ.
"""
import logging
import secrets
import threading
import time

from django.conf import settings
from django.db import IntegrityError, transaction

from .models import User

logger = logging.getLogger(__name__)

# JWKS-ийг давтан татахгүйн тулд кэшлэнэ.
_JWKS_TTL = 600
_jwks_lock = threading.Lock()
_jwks_client = None
_jwks_fetched_at = 0.0


class SupabaseSession:
    """`get_session()`-ийн буцаадаг AuthToken-той ижил интерфэйстэй."""

    def __init__(self, user, claims):
        self.user = user
        self.claims = claims

    # Supabase талын session-ийг Django устгахгүй: гарах үйлдлийг
    # Flutter тал Supabase дээр хийнэ. Энэ нь logout view-г унагаахгүйн тулд.
    def delete(self):
        return None


def _jwks():
    """Supabase төслийн нийтийн түлхүүрүүдийг (кэштэй) авна."""
    global _jwks_client, _jwks_fetched_at

    import jwt

    with _jwks_lock:
        fresh = time.monotonic() - _jwks_fetched_at < _JWKS_TTL
        if _jwks_client is not None and fresh:
            return _jwks_client

        url = f'{settings.SUPABASE_URL}/auth/v1/.well-known/jwks.json'
        _jwks_client = jwt.PyJWKClient(url, cache_keys=True)
        _jwks_fetched_at = time.monotonic()
        return _jwks_client


def verify_token(token):
    """Token-ийг шалгаад claims буцаана. Буруу бол None."""
    if not settings.SUPABASE_ENABLED or not token:
        return None

    try:
        import jwt
    except ImportError:  # pragma: no cover
        logger.error('PyJWT суулгаагүй байна: pip install PyJWT')
        return None

    issuer = f'{settings.SUPABASE_URL}/auth/v1'
    options = {'verify_aud': False}

    try:
        header = jwt.get_unverified_header(token)
    except Exception:
        return None

    algorithm = header.get('alg', '')

    # Шинэ төслүүд асимметр түлхүүр (ES256/RS256) ашигладаг — JWKS-ээр шалгана.
    if algorithm.startswith(('RS', 'ES', 'PS')):
        try:
            key = _jwks().get_signing_key_from_jwt(token).key
            return jwt.decode(
                token, key, algorithms=[algorithm], issuer=issuer,
                options=options,
            )
        except Exception as exc:
            logger.debug('Supabase JWKS шалгалт амжилтгүй: %s', exc)
            return None

    # Хуучин төслүүд HS256 + JWT secret ашигладаг.
    if algorithm == 'HS256' and settings.SUPABASE_JWT_SECRET:
        try:
            return jwt.decode(
                token, settings.SUPABASE_JWT_SECRET, algorithms=['HS256'],
                issuer=issuer, options=options,
            )
        except Exception as exc:
            logger.debug('Supabase HS256 шалгалт амжилтгүй: %s', exc)
            return None

    return None


def _display_name(claims):
    meta = claims.get('user_metadata') or {}
    for key in ('name', 'full_name', 'display_name'):
        value = meta.get(key)
        if isinstance(value, str) and value.strip():
            return value.strip()[:100]
    email = (claims.get('email') or '').strip()
    return email.split('@')[0][:100] if email else 'Хэрэглэгч'


def user_from_claims(claims):
    """Supabase хэрэглэгчийг локал User мөртэй холбоно (байхгүй бол үүсгэнэ)."""
    supabase_id = (claims.get('sub') or '').strip()
    if not supabase_id:
        return None

    email = (claims.get('email') or '').strip().lower()

    user = User.objects.filter(supabase_id=supabase_id).first()
    if user is not None:
        return _sync(user, claims, email)

    # Хуучин бүртгэлтэй хэрэглэгчийг имэйлээр нь олж холбоно, ингэснээр
    # өмнөх үйл ажиллагаа, сэтгэгдэл, байгууллагын төлөв нь хэвээр үлдэнэ.
    if email:
        existing = User.objects.filter(email__iexact=email).first()
        if existing is not None and not existing.supabase_id:
            existing.supabase_id = supabase_id
            existing.save(update_fields=['supabase_id'])
            return _sync(existing, claims, email)

    try:
        with transaction.atomic():
            user = User.objects.create(
                username=f'sb_{secrets.token_hex(12)}',
                email=email or f'{supabase_id}@supabase.local',
                name=_display_name(claims),
                supabase_id=supabase_id,
                # Supabase имэйлийг өөрөө баталгаажуулсан тул дахин шаардахгүй.
                email_verified=True,
            )
            user.set_unusable_password()
            user.save(update_fields=['password'])
            return user
    except IntegrityError:
        return User.objects.filter(supabase_id=supabase_id).first()


def _sync(user, claims, email):
    """Имэйл, нэр Supabase дээр өөрчлөгдсөн бол локал мөрөө шинэчилнэ."""
    changed = []

    if email and user.email.lower() != email:
        if not User.objects.filter(email__iexact=email).exclude(pk=user.pk).exists():
            user.email = email
            changed.append('email')

    if not user.email_verified:
        user.email_verified = True
        changed.append('email_verified')

    if not (user.name or '').strip():
        user.name = _display_name(claims)
        changed.append('name')

    if changed:
        user.save(update_fields=changed)

    return user


def get_supabase_session(request):
    header = request.headers.get('Authorization', '')
    if not header.startswith('Bearer ') or not header[7:]:
        return None

    claims = verify_token(header[7:].strip())
    if not claims:
        return None

    user = user_from_claims(claims)
    if user is None or not user.is_active:
        return None

    return SupabaseSession(user, claims)
