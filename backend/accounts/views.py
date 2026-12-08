import json
import logging
import re
from smtplib import SMTPException
from functools import wraps
from django.core.cache import cache
from django.core.exceptions import ValidationError, RequestDataTooBig
from django.core.validators import validate_email
from django.http import JsonResponse
from .models import OrganizationRequest, User
from .authentication import get_session as session
from django.utils import timezone
from django.utils.dateparse import parse_date
from django.db import transaction
from .services import (
    EmailAlreadyRegistered,
    EmailSendFailed,
    VerificationCooldown,
    VerificationRequired,
    register_user,
    login_user,
    organization_state,
    review_organization_request,
    send_verification,
    verify_email,
)
from .services import request_password_reset, reset_password

logger = logging.getLogger(__name__)

# Имэйл илгээхэд гарч болох бүх алдаа
MAIL_ERRORS = (EmailSendFailed, SMTPException, OSError)
MAIL_FAILED_MESSAGE = 'Имэйл илгээж чадсангүй. Түр хүлээгээд дахин оролдоно уу.'


def error(message, status=400):
    return JsonResponse({'message': message}, status=status)


def user_data(user):
    # ШИНЭ: хувь хүн / байгууллага ялгах мэдээлэл
    account_type, organization_status = organization_state(user)
    return {
        'id': user.pk,
        'name': user.name,
        'email': user.email,
        'phone': user.phone or '',
        'birth_date': user.birth_date.isoformat() if user.birth_date else '',
        'account_type': account_type,
        'organization_status': organization_status,
        'is_admin': bool(user.is_staff),
    }


# ШИНЭ: байгууллагын хүсэлтийн талбаруудыг шалгана
def organization_values(body):
    org_name = body.get('org_name')
    registry_number = body.get('registry_number')
    description = body.get('org_description', '')

    if not isinstance(org_name, str) or not 1 <= len(org_name.strip()) <= 200:
        raise ValueError('Байгууллагын нэрээ оруулна уу (200 хүртэл тэмдэгт).')
    if not isinstance(registry_number, str) or not registry_number.strip():
        raise ValueError('Улсын бүртгэлийн дугаараа оруулна уу.')

    registry_number = registry_number.strip()
    if not registry_number.isalnum() or len(registry_number) > 20:
        raise ValueError('Бүртгэлийн дугаар 20 хүртэл үсэг, тоо байна.')
    if not isinstance(description, str) or len(description) > 2000:
        raise ValueError('Тайлбар 2000 хүртэл тэмдэгт байна.')

    return {
        'org_name': org_name.strip(),
        'registry_number': registry_number,
        'description': description.strip(),
    }


def application_data(application):
    return {
        'id': application.pk,
        'user_id': application.user_id,
        'user_name': application.user.name,
        'user_email': application.user.email,
        'org_name': application.org_name,
        'registry_number': application.registry_number,
        'description': application.description,
        'status': application.status,
        'review_note': application.review_note,
        'created_at': application.created_at.isoformat(),
        'reviewed_at': (
            application.reviewed_at.isoformat() if application.reviewed_at else ''
        ),
    }


# ШИНЭ: зөвхөн admin эрхтэй хэрэглэгч нэвтрэх хэсэг
def admin_session(request):
    token = session(request)
    if token is None:
        return None, error('Нэвтэрнэ үү.', 401)
    if not token.user.is_staff:
        return None, error('Админ эрх шаардлагатай.', 403)
    return token, None


def endpoint(method, limited=False):
    def decorate(view):
        @wraps(view)
        def wrapped(request):
            if request.method != method:
                return error('Буруу хүсэлтийн төрөл.', 405)
            if limited:
                key = 'auth-attempt:' + request.META.get('REMOTE_ADDR', '')
                cache.add(key, 0, timeout=60)
                if cache.incr(key) > 20:
                    return error('Түр хүлээгээд дахин оролдоно уу.', 429)
            return view(request)
        return wrapped
    return decorate


# ШИНЭ: нэвтрэхэд имэйлийн оронд хэрэглэгчийн нэр (жишээ нь 'admin') зөвшөөрнө.
# Бүртгэл болон код дахин илгээхэд энэ зөвшөөрөл олгогдохгүй — зөвхөн имэйл.
def credentials(request, allow_username=False):
    try:
        body = json.loads(request.body)
    except (ValueError, UnicodeDecodeError, RequestDataTooBig):
        raise ValueError('Буруу хүсэлт.')
    if not isinstance(body, dict):
        raise ValueError('Буруу хүсэлт.')
    email, password = body.get('email'), body.get('password')
    if not isinstance(email, str) or not isinstance(password, str):
        raise ValueError('Имэйл болон нууц үг оруулна уу.')
    email = email.strip().lower()

    try:
        validate_email(email)
    except ValidationError:
        if not allow_username or not re.fullmatch(r'[a-z0-9._-]{3,150}', email):
            raise ValueError('Зөв имэйл оруулна уу.') from None

    if len(email) > 254 or not 8 <= len(password) <= 128:
        raise ValueError('Зөв имэйл болон 8–128 тэмдэгттэй нууц үг оруулна уу.')
    return body, email, password


@endpoint('GET')
def health(request):
    return JsonResponse({'status': 'ok'})


@endpoint('POST', limited=True)
def forgot_password(request):
    try:
        body = json.loads(request.body)
        email = body.get('email')
        if not isinstance(email, str) or len(email.strip()) > 254:
            raise ValueError
        validate_email(email.strip())
    except (ValueError, AttributeError, UnicodeDecodeError, ValidationError, RequestDataTooBig):
        return error('Зөв имэйл оруулна уу.')
    try:
        request_password_reset(email.strip().lower())
    except MAIL_ERRORS:
        logger.exception('Password reset email delivery failed')
        return error(MAIL_FAILED_MESSAGE, 503)
    return JsonResponse({'message': 'Бүртгэлтэй имэйл бол сэргээх код илгээгдэнэ. Имэйлээ шалгана уу.'})


@endpoint('POST', limited=True)
def reset_password_view(request):
    try:
        body, email, password = credentials(request)
        code = body.get('code')
        if not isinstance(code, str) or len(code) != 6 or not code.isascii() or not code.isdigit():
            return error('6 оронтой код оруулна уу.')
        success = reset_password(email=email, code=code, password=password)
    except ValueError as exc:
        return error(str(exc))
    except ValidationError as exc:
        return error(' '.join(exc.messages))
    if not success:
        return error('Код буруу эсвэл хугацаа дууссан байна. Шинэ код авна уу.')
    return JsonResponse({'message': 'Нууц үг шинэчлэгдлээ. Шинэ нууц үгээрээ нэвтэрнэ үү.'})


@endpoint('POST', limited=True)
def register(request):
    try:
        body, email, password = credentials(request)
    except ValueError as exc:
        return error(str(exc))
    name = body.get('name')
    if not isinstance(name, str) or not 1 <= len(name.strip()) <= 100:
        return error('Нэрээ оруулна уу (100 хүртэл тэмдэгт).')

    # ШИНЭ: хувь хүн эсвэл байгууллагаар бүртгүүлнэ
    account_type = body.get('account_type', User.INDIVIDUAL)
    if account_type not in (User.INDIVIDUAL, User.ORGANIZATION):
        return error('Бүртгэлийн төрөл буруу байна.')

    organization = None
    if account_type == User.ORGANIZATION:
        try:
            organization = organization_values(body)
        except ValueError as exc:
            return error(str(exc))

    try:
        register_user(
            name=name, email=email, password=password, organization=organization,
        )
    except EmailAlreadyRegistered:
        return error('Энэ имэйл бүртгэлтэй байна.', 409)
    except VerificationCooldown as exc:
        return error(str(exc), 429)
    except ValidationError as exc:
        return error(' '.join(exc.messages))
    except MAIL_ERRORS:
        logger.exception('Verification email delivery failed')
        return error(MAIL_FAILED_MESSAGE, 503)
    return JsonResponse(
        {
            'verification_required': True,
            'message': 'Имэйлд ирсэн 6 оронтой кодыг оруулна уу.',
            # ШИНЭ: байгууллагын хүсэлт admin руу очсоныг мэдэгдэнэ
            'organization_pending': organization is not None,
        },
        status=201,
    )


@endpoint('POST', limited=True)
def login(request):
    try:
        # ШИНЭ: admin нь 'admin' гэсэн хэрэглэгчийн нэрээр нэвтэрнэ
        _, email, password = credentials(request, allow_username=True)
    except ValueError as exc:
        return error(str(exc))
    try:
        result = login_user(request=request, email=email, password=password)
    except VerificationRequired:
        return JsonResponse({'verification_required': True, 'message': 'Имэйлээ баталгаажуулна уу.'}, status=403)
    if result is None:
        return error('Имэйл эсвэл нууц үг буруу байна.', 401)
    user, token = result
    return JsonResponse({'token': token, 'user': user_data(user)})


@endpoint('GET')
def me(request):
    token = session(request)
    return JsonResponse({'user': user_data(token.user)}) if token else error('Дахин нэвтэрнэ үү.', 401)


@endpoint('POST')
def logout(request):
    token = session(request)
    if token:
        token.delete()
    return JsonResponse({'message': 'Амжилттай гарлаа.'})


@endpoint('POST', limited=True)
def verify(request):
    try:
        body = json.loads(request.body)
        email, code = body.get('email'), body.get('code')
        if not isinstance(email, str) or not isinstance(code, str) or len(code) != 6 or not code.isascii() or not code.isdigit():
            raise ValueError
        validate_email(email.strip())
    except (ValueError, AttributeError, UnicodeDecodeError, ValidationError, RequestDataTooBig):
        return error('Имэйл болон 6 оронтой код оруулна уу.')
    result = verify_email(email=email.strip().lower(), code=code)
    if result is None:
        return error('Код буруу эсвэл хугацаа дууссан байна. Шинэ код авна уу.')
    user, token = result
    return JsonResponse({'token': token, 'user': user_data(user)})


@endpoint('POST', limited=True)
def resend_verification(request):
    try:
        _, email, password = credentials(request)
    except ValueError as exc:
        return error(str(exc))
    try:
        with transaction.atomic():
            user = User.objects.select_for_update().filter(
                email__iexact=email, is_active=True, email_verified=False
            ).first()
            if not user or not user.check_password(password):
                return error('Имэйл эсвэл нууц үг буруу байна.', 401)
            send_verification(user)
    except VerificationCooldown as exc:
        return error(str(exc), 429)
    except MAIL_ERRORS:
        logger.exception('Verification email delivery failed')
        return error(MAIL_FAILED_MESSAGE, 503)
    return JsonResponse({'message': 'Шинэ код илгээлээ.'})


# Хэрэглэгч өөрийн профайлаа засах
PROFILE_FIELDS = ('name', 'phone', 'birth_date')


@endpoint('POST')
def update_profile(request):
    token = session(request)
    if token is None:
        return error('Дахин нэвтэрнэ үү.', 401)
    try:
        body = json.loads(request.body)
    except (ValueError, UnicodeDecodeError, RequestDataTooBig):
        return error('Зөв JSON хүсэлт илгээнэ үү.')
    if not isinstance(body, dict):
        return error('JSON object илгээнэ үү.')

    unknown = set(body) - set(PROFILE_FIELDS)
    if unknown:
        return JsonResponse(
            {
                'message': 'Танигдахгүй талбар байна.',
                'errors': {field: ['Танигдахгүй талбар.'] for field in sorted(unknown)},
            },
            status=400,
        )

    user = token.user
    errors = {}

    if 'name' in body:
        name = body['name']
        if not isinstance(name, str) or not 1 <= len(name.strip()) <= 100:
            errors['name'] = ['Нэрээ 1–100 тэмдэгтээр бичнэ үү.']
        else:
            user.name = name.strip()

    if 'phone' in body:
        phone = body['phone']
        if not isinstance(phone, str) or len(phone.strip()) > 30:
            errors['phone'] = ['Утасны дугаар 30 тэмдэгтээс хэтрэхгүй байна.']
        else:
            phone = phone.strip()
            if phone and not all(char.isdigit() or char in '+-() ' for char in phone):
                errors['phone'] = ['Утасны дугаарт тоо болон + - ( ) л орно.']
            else:
                user.phone = phone

    if 'birth_date' in body:
        raw = body['birth_date']
        if raw in (None, ''):
            user.birth_date = None
        elif not isinstance(raw, str):
            errors['birth_date'] = ['Төрсөн огноог YYYY-MM-DD хэлбэрээр оруулна уу.']
        else:
            parsed = parse_date(raw.strip())
            if parsed is None:
                errors['birth_date'] = ['Төрсөн огноог YYYY-MM-DD хэлбэрээр оруулна уу.']
            elif parsed > timezone.localdate():
                errors['birth_date'] = ['Төрсөн огноо ирээдүйд байж болохгүй.']
            else:
                user.birth_date = parsed

    if errors:
        return JsonResponse({'message': 'Мэдээллээ шалгана уу.', 'errors': errors}, status=400)

    user.save(update_fields=['name', 'phone', 'birth_date'])
    return JsonResponse({'message': 'Профайлыг шинэчиллээ.', 'user': user_data(user)})

# ШИНЭ: admin — байгууллагын хүсэлтийн жагсаалт
@endpoint('GET')
def organization_requests(request):
    _, denied = admin_session(request)
    if denied:
        return denied

    status = request.GET.get('status', OrganizationRequest.PENDING)
    valid = dict(OrganizationRequest.STATUSES)
    applications = OrganizationRequest.objects.select_related('user')
    if status != 'all':
        if status not in valid:
            return error('Төлөв буруу байна.')
        applications = applications.filter(status=status)

    return JsonResponse({
        'requests': [application_data(item) for item in applications[:200]],
    })


# ШИНЭ: admin — хүсэлтийг зөвшөөрөх / татгалзах
@endpoint('POST')
def review_organization(request):
    token, denied = admin_session(request)
    if denied:
        return denied

    try:
        body = json.loads(request.body)
    except (ValueError, UnicodeDecodeError, RequestDataTooBig):
        return error('Буруу хүсэлт.')
    if not isinstance(body, dict):
        return error('Буруу хүсэлт.')

    try:
        application_id = int(body.get('request_id'))
    except (TypeError, ValueError):
        return error('Хүсэлтийн дугаар буруу байна.')

    approve = body.get('approve')
    if not isinstance(approve, bool):
        return error('Зөвшөөрөх эсэхийг тодорхойлно уу.')

    note = body.get('note', '')
    if not isinstance(note, str):
        return error('Тайлбар буруу байна.')

    application = (
        OrganizationRequest.objects.select_related('user')
        .filter(pk=application_id).first()
    )
    if application is None:
        return error('Хүсэлт олдсонгүй.', 404)

    try:
        review_organization_request(
            application=application, reviewer=token.user,
            approve=approve, note=note,
        )
    except ValueError as exc:
        return error(str(exc), 409)

    application.refresh_from_db()
    return JsonResponse({'request': application_data(application)})


# ШИНЭ: admin — бүртгэлтэй хэрэглэгч / байгууллагуудын жагсаалт
@endpoint('GET')
def admin_users(request):
    _, denied = admin_session(request)
    if denied:
        return denied

    kind = request.GET.get('type', 'all')
    users = User.objects.order_by('-date_joined')
    if kind == User.ORGANIZATION:
        users = users.filter(account_type=User.ORGANIZATION)
    elif kind == User.INDIVIDUAL:
        users = users.filter(account_type=User.INDIVIDUAL)
    elif kind != 'all':
        return error('Төрөл буруу байна.')

    rows = []
    for item in users.prefetch_related('organization_requests')[:500]:
        account_type, organization_status = organization_state(item)
        latest = item.organization_requests.first()
        rows.append({
            'id': item.pk,
            'name': item.name,
            'email': item.email,
            'phone': item.phone or '',
            'account_type': account_type,
            'organization_status': organization_status,
            'organization_name': latest.org_name if latest else '',
            'is_admin': bool(item.is_staff),
            'email_verified': bool(item.email_verified),
            'joined_at': item.date_joined.isoformat() if item.date_joined else '',
        })

    return JsonResponse({'users': rows})


# ШИНЭ: нэвтэрсэн хэрэглэгч байгууллага болох хүсэлт илгээнэ.
# Supabase-ээр бүртгүүлсний дараа Flutter тал үүнийг дуудна.
@endpoint('POST')
def organization_apply(request):
    token = session(request)
    if token is None:
        return error('Нэвтэрнэ үү.', 401)

    user = token.user
    if user.account_type == User.ORGANIZATION:
        return error('Та аль хэдийн байгууллага болсон байна.', 409)

    if user.organization_requests.filter(
        status=OrganizationRequest.PENDING,
    ).exists():
        return error('Таны хүсэлт хүлээгдэж байна.', 409)

    try:
        body = json.loads(request.body)
    except (ValueError, UnicodeDecodeError, RequestDataTooBig):
        return error('Буруу хүсэлт.')
    if not isinstance(body, dict):
        return error('Буруу хүсэлт.')

    try:
        values = organization_values(body)
    except ValueError as exc:
        return error(str(exc))

    application = OrganizationRequest.objects.create(
        user=user,
        org_name=values['org_name'],
        registry_number=values['registry_number'],
        description=values['description'],
    )
    return JsonResponse({'request': application_data(application)}, status=201)
