"""Server-side proxy for creating Bank3 QR invoices."""
import json
import re
from decimal import Decimal, InvalidOperation
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

from django.core.exceptions import RequestDataTooBig, ValidationError
from django.core.validators import validate_email
from django.http import JsonResponse
from django.views.decorators.cache import never_cache
from django.views.decorators.http import require_POST

from accounts.authentication import get_session


BANK3_BASE_URL = 'https://tusul-bank.onrender.com'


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
    if get_session(request) is None:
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
        if not isinstance(image, str) or not image or not isinstance(text, str):
            raise Bank3Error('Bank3 QR мэдээлэл буруу байна.')
        return JsonResponse({'qr_image': image, 'qrtext': text})
    except Bank3Error as exc:
        return JsonResponse({'message': str(exc)}, status=502)
