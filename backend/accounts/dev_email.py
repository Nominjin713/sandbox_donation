"""Хөгжүүлэлтийн имэйл backend: илгээж чадаагүй үед кодыг консол дээр харуулна.

Resend-ийн үнэгүй багц зөвхөн дансны эзний имэйл рүү илгээдэг. Өөр хаяг руу
илгээхэд 403 буцааж, бүртгэл бүхэлдээ 503 алдаанд унадаг байсан.

Энэ backend эхлээд тохируулсан жинхэнэ backend-ээр (Resend) илгээхийг оролдоно.
Амжилтгүй бол захиаг файлд хадгалахгүй — баталгаажуулах кодыг **backend-ийн
консол дээр** тод харуулаад бүртгэлийг үргэлжлүүлнэ.

Зөвхөн DEBUG=True үед идэвхжинэ (config/settings.py-г үзнэ үү). Нийтийн сервер
дээр жинхэнэ backend шууд ажиллана, илгээлт амжилтгүй бол алдаа өгнө.
"""
import logging
import re
import sys

from django.conf import settings
from django.core.mail import get_connection
from django.core.mail.backends.base import BaseEmailBackend

logger = logging.getLogger(__name__)

CODE_PATTERN = re.compile(r'\b\d{6}\b')


def _body(message):
    try:
        return message.body or ''
    except Exception:
        return ''


def _show(message, reason):
    """Баталгаажуулах кодыг консол дээр тод харуулна."""
    code = CODE_PATTERN.search(_body(message))
    recipients = ', '.join(message.to or []) or '(хүлээн авагчгүй)'

    lines = [
        '',
        '=' * 62,
        '  ИМЭЙЛ ИЛГЭЭГДСЭНГҮЙ — КОД ЭНД БАЙНА',
        '=' * 62,
        f'  Хүлээн авагч : {recipients}',
        f'  Гарчиг       : {message.subject}',
    ]
    if code:
        lines.append(f'  КОД          : {code.group()}')
    else:
        body = _body(message).strip()
        lines.append('  Агуулга      : ' + (body[:200] or '(хоосон)'))
    lines += [f'  Шалтгаан     : {reason}', '=' * 62, '']

    text = '\n'.join(lines)
    # Шууд stdout руу бичнэ: logging тохиргооноос үл хамааран үргэлж харагдана.
    try:
        sys.stdout.write(text + '\n')
        sys.stdout.flush()
    except Exception:
        logger.warning(text)


class FallbackEmailBackend(BaseEmailBackend):
    def send_messages(self, email_messages):
        if not email_messages:
            return 0

        primary = getattr(settings, 'PRIMARY_EMAIL_BACKEND', None)
        if primary and primary != 'accounts.dev_email.FallbackEmailBackend':
            try:
                connection = get_connection(backend=primary, fail_silently=False)
                return connection.send_messages(email_messages)
            except Exception as exc:
                reason = f'{type(exc).__name__}: {str(exc)[:120]}'
        else:
            reason = 'Имэйл үйлчилгээ тохируулаагүй'

        for message in email_messages:
            _show(message, reason)

        # Бүртгэл үргэлжлэхийн тулд амжилттай илгээсэн гэж тооцно.
        return len(email_messages)
