"""Server-side proxy for creating Bank3 QR invoices."""
import json
import re
from uuid import uuid4
from decimal import Decimal, InvalidOperation
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

from django.core.exceptions import RequestDataTooBig, ValidationError
from django.core.validators import validate_email
from django.core.cache import cache
from django.http import JsonResponse
from django.views.decorators.cache import never_cache
from django.views.decorators.http import require_POST

from accounts.authentication import get_session


BANK3_BASE_URL = 'https://tusul-bank.onrender.com'
INVOICE_TTL_SECONDS = 30 * 60


class Bank3Error(Exception):
    pass


def _post_bank3(path, body, session_token=None):
    headers = {'Content-Type': 'application/json'}
    if session_token:
        headers['Authorization'] = f'Bearer {session_token}'
    request = Request(
        f'{BANK3_BASE_URL}{path}',
        data=json.dumps(body).encode('utf-8'),
        headers=headers,
        method='POST',
    )
    try:
        with urlopen(request, timeout=20) as response:
            payload = json.loads(response.read())
    except HTTPError as exc:
        try:
            payload = json.loads(exc.read())
        except (ValueError, UnicodeDecodeError):
            raise Bank3Error('Bank3 хүсэлтийг зөвшөөрсөнгүй.') from None
        raise Bank3Error(_message(payload, 'Bank3 хүсэлтийг зөвшөөрсөнгүй.')) from None
    except (URLError, TimeoutError, OSError, ValueError, UnicodeDecodeError):
        raise Bank3Error('Bank3 сервертэй холбогдож чадсангүй.') from None

    if not isinstance(payload, dict) or payload.get('resultCode') != 200:
        raise Bank3Error(_message(payload, 'Bank3 хүсэлт амжилтгүй боллоо.'))
    return payload


def _message(payload, fallback):
    if isinstance(payload, dict):
        for key in ('message', 'error', 'resultMessage'):
            value = payload.get(key)
            if isinstance(value, str) and value:
                return value[:200]
    return fallback


def _first_data(payload, fallback):
    data = payload.get('data')
    if isinstance(data, list) and data and isinstance(data[0], dict):
        return data[0]
    raise Bank3Error(_message(payload, fallback))


@never_cache
@require_POST
def create_bank3_qr(request):
    user_session = get_session(request)
    if user_session is None:
        return JsonResponse({'message': 'Нэвтэрч орно уу.'}, status=401)

    try:
        body = json.loads(request.body)
    except (ValueError, UnicodeDecodeError, RequestDataTooBig):
        return JsonResponse({'message': 'Буруу хүсэлт.'}, status=400)
    if not isinstance(body, dict):
        return JsonResponse({'message': 'Буруу хүсэлт.'}, status=400)

    email = body.get('email')
    password_hash = body.get('passwordhash')
    description = body.get('description')
    try:
        if not isinstance(email, str):
            raise ValueError
        email = email.strip().lower()
        validate_email(email)
    except (ValueError, TypeError, ValidationError):
        return JsonResponse({'message': 'Bank3 имэйлээ зөв оруулна уу.'}, status=400)
    if not isinstance(password_hash, str) or not re.fullmatch(r'[0-9a-fA-F]{64}', password_hash):
        return JsonResponse({'message': 'Нууц үгийн SHA-256 утга буруу байна.'}, status=400)
    if not isinstance(description, str) or not description.strip() or len(description.strip()) > 50:
        return JsonResponse({'message': 'Гүйлгээний утга 1–50 тэмдэгт байна.'}, status=400)
    try:
        amount = Decimal(str(body.get('amount'))).quantize(Decimal('0.01'))
        if not amount.is_finite() or amount < Decimal('100.00') or amount > Decimal('999999999.99'):
            raise InvalidOperation
    except (InvalidOperation, ValueError, TypeError):
        return JsonResponse({'message': 'Гүйлгээний дүн буруу байна.'}, status=400)

    try:
        login = _post_bank3('/api/login/', {
            'action': 'login',
            'email': email,
            'passwordhash': password_hash.lower(),
        })
        account = _first_data(login, 'Bank3 нэвтрэх мэдээлэл буруу байна.')
        account_id = account.get('account_id')
        session_token = account.get('session_token')
        if account_id is None or not isinstance(session_token, str) or not session_token:
            raise Bank3Error('Bank3 нэвтрэх мэдээлэл дутуу байна.')

        account_result = _post_bank3(
            '/api/account/',
            {'action': 'getAccountNumber', 'account_id': account_id},
            session_token,
        )
        account_data = _first_data(account_result, 'Bank3 дансны мэдээлэл олдсонгүй.')
        account_token = account_data.get('account_token')
        if not isinstance(account_token, str) or not account_token:
            raise Bank3Error('Bank3 дансны токен олдсонгүй.')

        qr_result = _post_bank3(
            '/api/qr/',
            {
                'action': 'createQR',
                'account_id': account_id,
                'account_token': account_token,
                'amount': f'{amount:.2f}',
                'description': description.strip(),
            },
            session_token,
        )
        qr = _first_data(qr_result, 'QR нэхэмжлэл үүсгэж чадсангүй.')
        image, text = qr.get('qr_image'), qr.get('qrtext')
        qr_token = qr.get('qr_token')
        if (
            not isinstance(image, str) or not image or not isinstance(text, str)
            or not isinstance(qr_token, str) or not qr_token
        ):
            raise Bank3Error('Bank3 QR мэдээлэл буруу байна.')
        invoice_id = uuid4().hex
        cache.set(
            f'bank3-qr:{user_session.user.pk}:{invoice_id}',
            {
                'account_id': account_id,
                'session_token': session_token,
                'qr_token': qr_token,
            },
            timeout=INVOICE_TTL_SECONDS,
        )
        return JsonResponse({
            'qr_image': image,
            'qrtext': text,
            'invoice_id': invoice_id,
        })
    except Bank3Error as exc:
        return JsonResponse({'message': str(exc)}, status=502)


@never_cache
@require_POST
def bank3_qr_status(request):
    user_session = get_session(request)
    if user_session is None:
        return JsonResponse({'message': 'Нэвтэрч орно уу.'}, status=401)
    try:
        body = json.loads(request.body)
    except (ValueError, UnicodeDecodeError, RequestDataTooBig):
        return JsonResponse({'message': 'Буруу хүсэлт.'}, status=400)
    invoice_id = body.get('invoice_id') if isinstance(body, dict) else None
    if not isinstance(invoice_id, str) or not re.fullmatch(r'[0-9a-f]{32}', invoice_id):
        return JsonResponse({'message': 'Нэхэмжлэлийн дугаар буруу байна.'}, status=400)

    cache_key = f'bank3-qr:{user_session.user.pk}:{invoice_id}'
    invoice = cache.get(cache_key)
    if invoice is None:
        return JsonResponse({'message': 'Нэхэмжлэлийн хугацаа дууссан байна.'}, status=410)
    try:
        result = _post_bank3(
            '/api/qr/',
            {
                'action': 'getQRDetails',
                'account_id': invoice['account_id'],
                'qr_token': invoice['qr_token'],
            },
            invoice['session_token'],
        )
        details = _first_data(result, 'Нэхэмжлэлийн төлөв авахад алдаа гарлаа.')
        is_paid = details.get('is_paid')
        if not isinstance(is_paid, bool):
            raise Bank3Error('Bank3 төлбөрийн төлөв буруу байна.')
        if is_paid:
            cache.delete(cache_key)
        return JsonResponse({'is_paid': is_paid})
    except Bank3Error as exc:
        return JsonResponse({'message': str(exc)}, status=502)
