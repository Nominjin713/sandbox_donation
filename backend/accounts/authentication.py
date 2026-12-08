"""Resolve the explicit bearer session shared by protected API views.

ШИНЭ: Supabase Auth идэвхтэй үед `Authorization: Bearer <token>` нь Supabase-ийн
access token ч байж болно. Эхлээд Django-гийн өөрийн AuthToken-ийг шалгаад,
олдохгүй бол Supabase JWT гэж үзэж шалгана. Ингэснээр хуучин, шинэ хоёр
нэвтрэлт зэрэг ажиллаж, шилжилтийн үед апп тасрахгүй.
"""
from django.conf import settings
from django.utils import timezone

from .models import AuthToken
from .services import token_digest


def get_session(request):
    header = request.headers.get('Authorization', '')
    if not header.startswith('Bearer ') or not header[7:]:
        return None

    token = AuthToken.objects.select_related('user').filter(
        digest=token_digest(header[7:]), expires_at__gt=timezone.now(),
        user__is_active=True, user__email_verified=True,
    ).first()
    if token is not None:
        return token

    if getattr(settings, 'SUPABASE_ENABLED', False):
        from .supabase_auth import get_supabase_session
        return get_supabase_session(request)

    return None
