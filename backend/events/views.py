import base64
import binascii
import json
import logging
import os
from uuid import uuid4
from urllib.error import HTTPError, URLError
from urllib.parse import unquote, urlsplit
from urllib.request import Request, urlopen

from django.conf import settings
from django.core.exceptions import RequestDataTooBig, ValidationError
from django.http import JsonResponse
from django.db.models import Count, Exists, OuterRef, Value, BooleanField, Q
from django.utils import timezone
from django.utils.dateparse import parse_datetime

from accounts.authentication import get_session
from accounts.views import admin_session  # ШИНЭ: админы эрх шалгах

from .models import CommentLike, Event, EventComment, EventRegistration
from .services import EventAlreadyExists, RegistrationUnavailable, create_event, register_participant, cancel_participation

REQUIRED_FIELDS = (
    'baiguullagiindugaar', 'angilaliindugaar', 'garchig', 'bairshil',
    'ehleh_ognoo', 'duusah_ognoo', 'oroltsohchdiin_too',
)
OPTIONAL_FIELDS = ('argahemjeeniidugaar', 'tulwiindugaar', 'tailbar')
# ШИНЭ: зургийн талбар (create_event()-д дамжуулахгүй, тусад нь хадгална)
IMAGE_FIELD = 'zurag'
# ШИНЭ: хандивын дансны талбарууд ба тэмдэгтийн дээд хязгаар
BANK_FIELDS = {'bank_name': 100, 'bank_account': 30, 'bank_holder': 100}
MAX_IMAGE_BYTES = 5 * 1024 * 1024  # 5 MB
logger = logging.getLogger(__name__)


# ШИНЭ: хандивын дансны утгыг шалгана. partial=True үед зөвхөн ирсэн талбарыг авна.
def bank_values(body, partial=False):
    values, errors = {}, {}
    for field, limit in BANK_FIELDS.items():
        if field not in body:
            if not partial:
                values[field] = ''
            continue
        raw = body[field]
        if raw is None:
            raw = ''
        if not isinstance(raw, str):
            errors[field] = ['Текст утга оруулна уу.']
            continue
        raw = raw.strip()
        if len(raw) > limit:
            errors[field] = [f'{limit} тэмдэгтээс хэтрэхгүй байна.']
            continue
        if field == 'bank_account' and raw and not all(ch.isdigit() or ch in ' -' for ch in raw):
            errors[field] = ['Дансны дугаарт зөвхөн тоо, зай, зураас орно.']
            continue
        values[field] = raw
    return values, errors


def event_data(event, user=None):
    data = {field: getattr(event, event._meta.get_field(field).attname)
            for field in REQUIRED_FIELDS + OPTIONAL_FIELDS}
    data[IMAGE_FIELD] = event.zurag or ''  # ШИНЭ
    for field in BANK_FIELDS:  # ШИНЭ: хандивын данс
        data[field] = getattr(event, field) or ''
    data['participant_count'] = getattr(event, 'participant_count', None)
    if data['participant_count'] is None:
        data['participant_count'] = event.registrations.filter(status_id='registered').count()
    data['is_joined'] = getattr(event, 'is_joined', None)
    if data['is_joined'] is None:
        data['is_joined'] = bool(user and event.registrations.filter(user=user, status_id='registered').exists())
    data['is_owner'] = bool(
        user and event.baiguullagiindugaar.owner_id == user.pk
    )
    # ШИНЭ: зохион байгуулагч хувь хүн үү, байгууллага уу (тэмдэг ялгахад)
    owner = event.baiguullagiindugaar.owner
    data['organizer_type'] = owner.account_type if owner else ''
    return data


def event_query(request, token=None):
    if token is None:
        token = get_session(request)
    joined = Exists(EventRegistration.objects.filter(event=OuterRef('pk'), user=token.user, status_id='registered')) if token else Value(False, output_field=BooleanField())
    # ШИНЭ: organizer_type уншихад эзэмшигч бүрт нэмэлт query явуулахгүйн тулд
    # зохион байгуулагч болон түүний эзэмшигчийг урьдчилж авна.
    return Event.objects.select_related('baiguullagiindugaar__owner').annotate(participant_count=Count('registrations', filter=Q(registrations__status_id='registered')), is_joined=joined)


# ШИНЭ: файлын эхний байтуудаар зургийн төрлийг шалгана
# (хэрэглэгчийн өгсөн нэр, өргөтгөлд итгэхгүй)
def _image_extension(data):
    if data.startswith(b'\xff\xd8\xff'):
        return 'jpg'
    if data.startswith(b'\x89PNG\r\n\x1a\n'):
        return 'png'
    if data[:6] in (b'GIF87a', b'GIF89a'):
        return 'gif'
    if data[:4] == b'RIFF' and data[8:12] == b'WEBP':
        return 'webp'
    return None


# ШИНЭ: зөвхөн манай серверт байршуулсан зургийг хүлээн авна
def _is_uploaded_image(request, url):
    if not isinstance(url, str) or '..' in url:
        return False
    local_prefix = request.build_absolute_uri(settings.MEDIA_URL + 'events/')
    if url.startswith(local_prefix):
        return True

    cloudinary_url = os.environ.get('CLOUDINARY_URL', '')
    parsed_config = urlsplit(cloudinary_url)
    cloud_name = parsed_config.hostname
    if not cloud_name:
        return False
    parsed_image = urlsplit(url)
    return (
        parsed_image.scheme == 'https'
        and parsed_image.hostname == 'res.cloudinary.com'
        and parsed_image.path.startswith(f'/{cloud_name}/image/upload/')
    )


# ШИНЭ: Cloudinary байхгүй үед зургийг серверийн media хавтсанд хадгална.
def _save_image_locally(request, data, extension):
    folder = os.path.join(settings.MEDIA_ROOT, 'events')
    os.makedirs(folder, exist_ok=True)
    name = f'{uuid4().hex}.{extension}'
    with open(os.path.join(folder, name), 'wb') as handle:
        handle.write(data)
    return request.build_absolute_uri(f'{settings.MEDIA_URL}events/{name}')


def _save_image_to_cloudinary(data, extension):
    cloudinary_url = os.environ.get('CLOUDINARY_URL', '')
    config = urlsplit(cloudinary_url)
    cloud_name = config.hostname
    api_key = unquote(config.username or '')
    api_secret = unquote(config.password or '')
    if not all((cloud_name, api_key, api_secret)):
        raise ValueError('CLOUDINARY_URL is not configured.')

    public_id = uuid4().hex
    fields = {
        'folder': 'events',
        'public_id': public_id,
    }

    boundary = f'----donation-{uuid4().hex}'
    chunks = []
    for key, value in fields.items():
        chunks.extend((
            f'--{boundary}\r\n'.encode(),
            f'Content-Disposition: form-data; name="{key}"\r\n\r\n'.encode(),
            str(value).encode('utf-8'),
            b'\r\n',
        ))
    chunks.extend((
        f'--{boundary}\r\n'.encode(),
        f'Content-Disposition: form-data; name="file"; filename="{public_id}.{extension}"\r\n'.encode(),
        f'Content-Type: image/{"jpeg" if extension == "jpg" else extension}\r\n\r\n'.encode(),
        data,
        b'\r\n',
        f'--{boundary}--\r\n'.encode(),
    ))
    request = Request(
        f'https://api.cloudinary.com/v1_1/{cloud_name}/image/upload',
        data=b''.join(chunks),
        headers={
            'Content-Type': f'multipart/form-data; boundary={boundary}',
            'Authorization': 'Basic ' + base64.b64encode(
                f'{api_key}:{api_secret}'.encode('utf-8')
            ).decode('ascii'),
        },
        method='POST',
    )
    with urlopen(request, timeout=30) as response:
        result = json.loads(response.read())
    secure_url = result.get('secure_url')
    if not isinstance(secure_url, str) or not _is_uploaded_image_url(secure_url, cloud_name):
        raise ValueError('Cloudinary returned an invalid image URL.')
    return secure_url


def _is_uploaded_image_url(url, cloud_name):
    parsed = urlsplit(url)
    return (
        parsed.scheme == 'https'
        and parsed.hostname == 'res.cloudinary.com'
        and parsed.path.startswith(f'/{cloud_name}/image/upload/')
    )


# ШИНЭ: зураг байршуулах
def upload_image(request):
    if request.method != 'POST':
        response = JsonResponse({'message': 'POST хүсэлт илгээнэ үү.'}, status=405)
        response['Allow'] = 'POST'
        return response
    token = get_session(request)
    if token is None:
        return JsonResponse({'message': 'Зураг оруулахын тулд нэвтэрнэ үү.'}, status=401)
    if request.content_type != 'application/json':
        return JsonResponse({'message': 'application/json төрлөөр мэдээллээ илгээнэ үү.'}, status=415)
    try:
        body = json.loads(request.body)
    except RequestDataTooBig:
        return JsonResponse({'message': 'Зургийн хэмжээ 5MB-аас ихгүй байх ёстой.'}, status=413)
    except (ValueError, UnicodeDecodeError):
        return JsonResponse({'message': 'Зөв JSON хүсэлт илгээнэ үү.'}, status=400)
    if not isinstance(body, dict) or not isinstance(body.get('data'), str) or not body['data']:
        return JsonResponse({'message': 'Зургийн өгөгдөл олдсонгүй.'}, status=400)
    try:
        data = base64.b64decode(body['data'], validate=True)
    except (binascii.Error, ValueError):
        return JsonResponse({'message': 'Зургийн өгөгдөл буруу байна.'}, status=400)
    if len(data) > MAX_IMAGE_BYTES:
        return JsonResponse({'message': 'Зургийн хэмжээ 5MB-аас ихгүй байх ёстой.'}, status=413)
    extension = _image_extension(data)
    if extension is None:
        return JsonResponse({'message': 'Зөвхөн JPG, PNG, WEBP, GIF зураг оруулна уу.'}, status=400)
    try:
        url = _save_image_to_cloudinary(data, extension)
    except ValueError as exc:
        if str(exc) == 'CLOUDINARY_URL is not configured.':
            # ШИНЭ: Cloudinary тохируулаагүй бол (жишээ нь локал хөгжүүлэлт)
            # зургийг MEDIA_ROOT дотор хадгална.
            try:
                url = _save_image_locally(request, data, extension)
            except OSError:
                logger.exception('Local image save failed.')
                return JsonResponse({'message': 'Зургийг хадгалж чадсангүй.'}, status=503)
            return JsonResponse({'url': url}, status=201)
        logger.exception('Cloudinary returned an invalid upload response.')
        return JsonResponse({'message': 'Зургийг хадгалах үйлчилгээ алдаа буцаалаа.'}, status=502)
    except (HTTPError, URLError, TimeoutError, json.JSONDecodeError):
        logger.exception('Cloudinary image upload failed.')
        return JsonResponse({'message': 'Зураг хадгалах үйлчилгээтэй холбогдож чадсангүй.'}, status=502)
    return JsonResponse({'url': url}, status=201)


def create(request):
    if request.method != 'POST':
        response = JsonResponse({'message': 'POST хүсэлт илгээнэ үү.'}, status=405)
        response['Allow'] = 'POST'
        return response
    token = get_session(request)
    if token is None:
        return JsonResponse({'message': 'Имэйлээ баталгаажуулсан бүртгэлээр нэвтэрнэ үү.'}, status=401)
    if request.content_type != 'application/json':
        return JsonResponse({'message': 'application/json төрлөөр мэдээллээ илгээнэ үү.'}, status=415)
    try:
        body = json.loads(request.body)
    except RequestDataTooBig:
        return JsonResponse({'message': 'Хүсэлтийн хэмжээ хэтэрсэн байна.'}, status=413)
    except (ValueError, UnicodeDecodeError):
        return JsonResponse({'message': 'Зөв JSON хүсэлт илгээнэ үү.'}, status=400)
    if not isinstance(body, dict):
        return JsonResponse({'message': 'JSON object илгээнэ үү.'}, status=400)
    unknown = set(body) - set(REQUIRED_FIELDS + OPTIONAL_FIELDS + (IMAGE_FIELD,) + tuple(BANK_FIELDS))
    if unknown:
        return JsonResponse({'message': 'Танигдахгүй талбар байна.',
                             'errors': {field: ['Танигдахгүй талбар.'] for field in sorted(unknown)}}, status=400)
    # ШИНЭ: зургийн URL-ыг шалгах
    image = body.get(IMAGE_FIELD) or ''
    if not isinstance(image, str) or len(image) > 500 or (image and not _is_uploaded_image(request, image)):
        return JsonResponse({'message': 'Зургаа дахин оруулна уу.',
                             'errors': {IMAGE_FIELD: ['Зураг буруу байна.']}}, status=400)
    # ШИНЭ: хандивын дансыг шалгах
    bank, bank_errors = bank_values(body)
    if bank_errors:
        return JsonResponse({'message': 'Дансны мэдээллээ шалгана уу.', 'errors': bank_errors}, status=400)
    values = {field: body.get(field) for field in REQUIRED_FIELDS}
    values.update({field: body[field] for field in OPTIONAL_FIELDS if field in body})
    try:
        event = create_event(**values, owner=token.user)
    except EventAlreadyExists as exc:
        return JsonResponse({'message': 'Үйл ажиллагааны дугаар давхардсан байна.', 'errors': exc.message_dict}, status=409)
    except ValidationError as exc:
        return JsonResponse({'message': 'Мэдээллээ шалгана уу.', 'errors': exc.message_dict}, status=400)
    # ШИНЭ: зураг болон хандивын дансыг хадгалах
    updated = []
    if image:
        event.zurag = image
        updated.append(IMAGE_FIELD)
    for field, value in bank.items():
        if value:
            setattr(event, field, value)
            updated.append(field)
    if updated:
        event.save(update_fields=updated)
    return JsonResponse({'message': 'Үйл ажиллагаа амжилттай үүсгэлээ.',
                         'event': event_data(event, token.user)}, status=201)


def edit(request, event_id):
    if request.method != 'POST':
        response = JsonResponse({'message': 'POST хүсэлт илгээнэ үү.'}, status=405)
        response['Allow'] = 'POST'
        return response
    token = get_session(request)
    if token is None:
        return JsonResponse({'message': 'Дахин нэвтэрнэ үү.'}, status=401)
    event = Event.objects.select_related('baiguullagiindugaar').filter(pk=event_id).first()
    if event is None:
        return JsonResponse({'message': 'Үйл ажиллагаа олдсонгүй.'}, status=404)
    if event.baiguullagiindugaar.owner_id != token.user_id:
        return JsonResponse({'message': 'Зөвхөн үүсгэсэн хэрэглэгч засах боломжтой.'}, status=403)
    if request.content_type != 'application/json':
        return JsonResponse({'message': 'application/json төрлөөр мэдээллээ илгээнэ үү.'}, status=415)
    try:
        body = json.loads(request.body)
    except RequestDataTooBig:
        return JsonResponse({'message': 'Хүсэлтийн хэмжээ хэтэрсэн байна.'}, status=413)
    except (ValueError, UnicodeDecodeError):
        return JsonResponse({'message': 'Зөв JSON хүсэлт илгээнэ үү.'}, status=400)
    if not isinstance(body, dict):
        return JsonResponse({'message': 'JSON object илгээнэ үү.'}, status=400)
    allowed = set(REQUIRED_FIELDS) | {'tailbar', IMAGE_FIELD} | set(BANK_FIELDS)
    unknown = set(body) - allowed
    if unknown:
        return JsonResponse({'message': 'Танигдахгүй талбар байна.',
                             'errors': {field: ['Танигдахгүй талбар.'] for field in sorted(unknown)}}, status=400)
    organization_id = body.get('baiguullagiindugaar', event.baiguullagiindugaar_id)
    if not isinstance(organization_id, str) or organization_id != event.baiguullagiindugaar_id:
        return JsonResponse({'message': 'Үүсгэсэн байгууллагыг өөрчлөх боломжгүй.'}, status=400)

    for field in ('garchig', 'tailbar', 'bairshil'):
        if field in body:
            if not isinstance(body[field], str):
                return JsonResponse({'message': 'Мэдээллээ шалгана уу.',
                                     'errors': {field: ['Текст утга оруулна уу.']}}, status=400)
            setattr(event, field, body[field].strip())
    if 'angilaliindugaar' in body:
        if not isinstance(body['angilaliindugaar'], str):
            return JsonResponse({'message': 'Мэдээллээ шалгана уу.',
                                 'errors': {'angilaliindugaar': ['Текст утга оруулна уу.']}}, status=400)
        event.angilaliindugaar_id = body['angilaliindugaar']
    if 'oroltsohchdiin_too' in body:
        if type(body['oroltsohchdiin_too']) is not int:
            return JsonResponse({'message': 'Мэдээллээ шалгана уу.',
                                 'errors': {'oroltsohchdiin_too': ['Бүхэл тоо оруулна уу.']}}, status=400)
        event.oroltsohchdiin_too = body['oroltsohchdiin_too']
    for field in ('ehleh_ognoo', 'duusah_ognoo'):
        if field in body:
            value = body[field]
            try:
                parsed = parse_datetime(value) if isinstance(value, str) else None
            except ValueError:
                parsed = None
            if parsed is None or timezone.is_naive(parsed):
                return JsonResponse({'message': 'Мэдээллээ шалгана уу.',
                                     'errors': {field: ['Цагийн бүстэй ISO 8601 огноо оруулна уу.']}}, status=400)
            setattr(event, field, parsed)

    image = body.get(IMAGE_FIELD, event.zurag) or ''
    if not isinstance(image, str) or len(image) > 500 or (image and not _is_uploaded_image(request, image)):
        return JsonResponse({'message': 'Зургаа дахин оруулна уу.',
                             'errors': {IMAGE_FIELD: ['Зураг буруу байна.']}}, status=400)
    event.zurag = image
    # ШИНЭ: хандивын данс
    bank, bank_errors = bank_values(body, partial=True)
    if bank_errors:
        return JsonResponse({'message': 'Дансны мэдээллээ шалгана уу.', 'errors': bank_errors}, status=400)
    for field, value in bank.items():
        setattr(event, field, value)
    try:
        event.full_clean(validate_unique=False)
    except ValidationError as exc:
        return JsonResponse({'message': 'Мэдээллээ шалгана уу.', 'errors': exc.message_dict}, status=400)
    event.save()
    return JsonResponse({'message': 'Үйл ажиллагааг шинэчиллээ.',
                         'event': event_data(event, token.user)})


def delete(request, event_id):
    if request.method != 'POST':
        response = JsonResponse({'message': 'POST хүсэлт илгээнэ үү.'}, status=405)
        response['Allow'] = 'POST'
        return response
    token = get_session(request)
    if token is None:
        return JsonResponse({'message': 'Дахин нэвтэрнэ үү.'}, status=401)
    event = Event.objects.select_related('baiguullagiindugaar').filter(pk=event_id).first()
    if event is None:
        return JsonResponse({'message': 'Үйл ажиллагаа олдсонгүй.'}, status=404)
    if event.baiguullagiindugaar.owner_id != token.user_id:
        return JsonResponse({'message': 'Зөвхөн үүсгэсэн хэрэглэгч устгах боломжтой.'}, status=403)
    event.delete()
    return JsonResponse({'message': 'Үйл ажиллагааг устгалаа.'})


def event_home(request):
    if request.method != 'GET':
        response = JsonResponse({'message': 'GET хүсэлт илгээнэ үү.'}, status=405)
        response['Allow'] = 'GET'
        return response
    try:
        limit, offset = int(request.GET.get('limit', '20')), int(request.GET.get('offset', '0'))
        if not 1 <= limit <= 100 or not 0 <= offset <= 2147483647:
            raise ValueError
    except ValueError:
        return JsonResponse({'message': 'limit 1–100, offset 0–2147483647 байна.'}, status=400)
    token = get_session(request)
    events = event_query(request, token)
    query = request.GET.get('q', '').strip()
    category = request.GET.get('category', '').strip()
    if query:
        events = events.filter(Q(garchig__icontains=query) | Q(bairshil__icontains=query))
    if category:
        events = events.filter(angilaliindugaar=category)
    if request.GET.get('upcoming') == 'true':
        events = events.filter(duusah_ognoo__gt=timezone.now())
    # ШИНЭ: эхлэх огнооны он / сараар шүүх
    for field, name, low, high in (('year', 'ehleh_ognoo__year', 1970, 2100),
                                   ('month', 'ehleh_ognoo__month', 1, 12)):
        raw = request.GET.get(field, '').strip()
        if not raw:
            continue
        try:
            value = int(raw)
        except ValueError:
            return JsonResponse({'message': f'{field} буруу байна.'}, status=400)
        if not low <= value <= high:
            return JsonResponse({'message': f'{field} {low}–{high} хооронд байна.'}, status=400)
        events = events.filter(**{name: value})
    count = events.count()
    rows = list(events.order_by('ehleh_ognoo', 'pk')[offset:offset + limit])
    user = token.user if token else None
    return JsonResponse({'events': [event_data(event, user) for event in rows], 'count': count,
                         'next_offset': offset + limit if offset + limit < count else None})


def detail(request, event_id):
    if request.method != 'GET':
        response = JsonResponse({'message': 'GET хүсэлт илгээнэ үү.'}, status=405)
        response['Allow'] = 'GET'
        return response
    token = get_session(request)
    event = event_query(request, token).filter(pk=event_id).first()
    user = token.user if token else None
    return JsonResponse({'event': event_data(event, user)}) if event else JsonResponse({'message': 'Үйл ажиллагаа олдсонгүй.'}, status=404)


def participation(request, event_id, cancel=False):
    if request.method != 'POST':
        response = JsonResponse({'message': 'POST хүсэлт илгээнэ үү.'}, status=405)
        response['Allow'] = 'POST'
        return response
    token = get_session(request)
    if token is None:
        return JsonResponse({'message': 'Дахин нэвтэрнэ үү.'}, status=401)
    try:
        action = cancel_participation if cancel else register_participant
        event = action(event_id=event_id, user=token.user)
    except Event.DoesNotExist:
        return JsonResponse({'message': 'Үйл ажиллагаа олдсонгүй.'}, status=404)
    except RegistrationUnavailable as exc:
        return JsonResponse({'message': str(exc)}, status=409)
    return JsonResponse({'event': event_data(event, token.user)})
def my_events(request):
    if request.method != 'GET':
        response = JsonResponse({'message': 'GET хүсэлт илгээнэ үү.'}, status=405)
        response['Allow'] = 'GET'
        return response
    token = get_session(request)
    if token is None:
        return JsonResponse({'message': 'Дахин нэвтэрнэ үү.'}, status=401)
    registered_ids = EventRegistration.objects.filter(
        user=token.user, status_id='registered'
    ).values('event_id')
    events = event_query(request).filter(pk__in=registered_ids)
    now = timezone.now()
    upcoming = events.filter(duusah_ognoo__gt=now).order_by('ehleh_ognoo', 'pk')
    past = events.filter(duusah_ognoo__lte=now).order_by('-ehleh_ognoo', 'pk')
    return JsonResponse({
        'upcoming': [event_data(event, token.user) for event in upcoming],
        'past': [event_data(event, token.user) for event in past],
    })
    


# --- ШИНЭ: Сэтгэгдэл ---

MAX_COMMENTS = 200


def comment_data(comment, user=None, with_replies=False):
    author = comment.user
    like_count = getattr(comment, 'like_count', None)
    if like_count is None:
        like_count = comment.likes.count()
    liked = getattr(comment, 'liked_by_me', None)
    if liked is None:
        liked = bool(user and comment.likes.filter(user=user).exists())
    data = {
        'id': comment.pk,
        'parent_id': comment.parent_id,
        'content': comment.content,
        'zurag': comment.zurag or '',
        'author_name': (getattr(author, 'name', '') or author.get_username()),
        'created_at': comment.created_at.isoformat(),
        'is_mine': bool(user and author.pk == user.pk),
        'like_count': like_count,
        'liked_by_me': bool(liked),
    }
    if with_replies:
        replies = sorted(comment.replies.all(), key=lambda row: (row.created_at, row.pk))
        data['replies'] = [comment_data(reply, user) for reply in replies]
        data['reply_count'] = len(replies)
    return data


def _comment_queryset(event, user):
    liked = Exists(CommentLike.objects.filter(comment=OuterRef('pk'), user=user)) if user \
        else Value(False, output_field=BooleanField())
    return (EventComment.objects.filter(event=event)
            .select_related('user')
            .annotate(like_count=Count('likes', distinct=True), liked_by_me=liked))


def comments(request, event_id):
    """GET  — сэтгэгдлийн жагсаалт (нэвтрээгүй ч харна)
       POST — шинэ сэтгэгдэл эсвэл хариу бичих (нэвтэрсэн байх ёстой)"""
    if request.method not in ('GET', 'POST'):
        response = JsonResponse({'message': 'GET эсвэл POST хүсэлт илгээнэ үү.'}, status=405)
        response['Allow'] = 'GET, POST'
        return response

    event = Event.objects.filter(pk=event_id).first()
    if event is None:
        return JsonResponse({'message': 'Үйл ажиллагаа олдсонгүй.'}, status=404)

    token = get_session(request)
    user = token.user if token else None

    if request.method == 'POST':
        if token is None:
            return JsonResponse({'message': 'Сэтгэгдэл бичихийн тулд нэвтэрнэ үү.'}, status=401)
        if request.content_type != 'application/json':
            return JsonResponse({'message': 'application/json төрлөөр мэдээллээ илгээнэ үү.'}, status=415)
        try:
            body = json.loads(request.body)
        except RequestDataTooBig:
            return JsonResponse({'message': 'Сэтгэгдэл хэт урт байна.'}, status=413)
        except (ValueError, UnicodeDecodeError):
            return JsonResponse({'message': 'Зөв JSON хүсэлт илгээнэ үү.'}, status=400)
        if not isinstance(body, dict):
            return JsonResponse({'message': 'JSON object илгээнэ үү.'}, status=400)

        unknown = set(body) - {'content', 'zurag', 'parent'}
        if unknown:
            return JsonResponse({'message': 'Танигдахгүй талбар байна.',
                                 'errors': {field: ['Танигдахгүй талбар.'] for field in sorted(unknown)}},
                                status=400)

        content = body.get('content') or ''
        if not isinstance(content, str):
            return JsonResponse({'message': 'Сэтгэгдлээ бичнэ үү.',
                                 'errors': {'content': ['Текст утга оруулна уу.']}}, status=400)
        content = content.strip()
        if len(content) > EventComment.MAX_LENGTH:
            return JsonResponse({'message': f'Сэтгэгдэл {EventComment.MAX_LENGTH} тэмдэгтээс хэтрэхгүй байх ёстой.',
                                 'errors': {'content': ['Сэтгэгдэл хэт урт байна.']}}, status=400)

        image = body.get('zurag') or ''
        if not isinstance(image, str) or len(image) > 500 or (image and not _is_uploaded_image(request, image)):
            return JsonResponse({'message': 'Зургаа дахин оруулна уу.',
                                 'errors': {'zurag': ['Зураг буруу байна.']}}, status=400)

        if not content and not image:
            return JsonResponse({'message': 'Сэтгэгдэл эсвэл зураг оруулна уу.',
                                 'errors': {'content': ['Сэтгэгдэл хоосон байж болохгүй.']}}, status=400)

        parent = None
        parent_id = body.get('parent')
        if parent_id not in (None, ''):
            if not isinstance(parent_id, int):
                return JsonResponse({'message': 'Хариу бичих сэтгэгдлийг олсонгүй.',
                                     'errors': {'parent': ['Бүхэл тоо оруулна уу.']}}, status=400)
            parent = EventComment.objects.filter(pk=parent_id, event=event).first()
            if parent is None:
                return JsonResponse({'message': 'Хариу бичих сэтгэгдэл олдсонгүй.'}, status=404)
            # Хариуны хариуг үндсэн сэтгэгдэл рүү нь холбоно (нэг түвшин).
            if parent.parent_id:
                parent = parent.parent

        comment = EventComment.objects.create(event=event, user=token.user, content=content,
                                              zurag=image, parent=parent)
        return JsonResponse({'message': 'Сэтгэгдэл нэмэгдлээ.',
                             'comment': comment_data(comment, user, with_replies=parent is None)},
                            status=201)

    rows = list(_comment_queryset(event, user)
                .filter(parent__isnull=True)
                .prefetch_related('replies__user', 'replies__likes')
                .order_by('-created_at', '-id')[:MAX_COMMENTS])
    total = EventComment.objects.filter(event=event).count()
    return JsonResponse({
        'comments': [comment_data(comment, user, with_replies=True) for comment in rows],
        'count': total,
    })


def comment_delete(request, event_id, comment_id):
    """Өөрийн сэтгэгдэл, эсвэл арга хэмжээг үүсгэсэн хүн устгаж болно."""
    if request.method != 'POST':
        response = JsonResponse({'message': 'POST хүсэлт илгээнэ үү.'}, status=405)
        response['Allow'] = 'POST'
        return response
    token = get_session(request)
    if token is None:
        return JsonResponse({'message': 'Дахин нэвтэрнэ үү.'}, status=401)
    comment = (EventComment.objects
               .select_related('event__baiguullagiindugaar')
               .filter(pk=comment_id, event_id=event_id).first())
    if comment is None:
        return JsonResponse({'message': 'Сэтгэгдэл олдсонгүй.'}, status=404)
    is_author = comment.user_id == token.user_id
    is_event_owner = comment.event.baiguullagiindugaar.owner_id == token.user_id
    if not (is_author or is_event_owner):
        return JsonResponse({'message': 'Зөвхөн өөрийн сэтгэгдлийг устгах боломжтой.'}, status=403)
    comment.delete()
    return JsonResponse({'message': 'Сэтгэгдлийг устгалаа.'})


def comment_like(request, event_id, comment_id):
    """ШИНЭ: like дарах / буцаах (toggle)."""
    if request.method != 'POST':
        response = JsonResponse({'message': 'POST хүсэлт илгээнэ үү.'}, status=405)
        response['Allow'] = 'POST'
        return response
    token = get_session(request)
    if token is None:
        return JsonResponse({'message': 'Таалагдсан товч дарахын тулд нэвтэрнэ үү.'}, status=401)
    comment = EventComment.objects.filter(pk=comment_id, event_id=event_id).select_related('user').first()
    if comment is None:
        return JsonResponse({'message': 'Сэтгэгдэл олдсонгүй.'}, status=404)
    like = CommentLike.objects.filter(comment=comment, user=token.user).first()
    if like is None:
        CommentLike.objects.create(comment=comment, user=token.user)
    else:
        like.delete()
    return JsonResponse({'comment': comment_data(comment, token.user)})


# ШИНЭ: admin — үйл ажиллагааны жагсаалт.
# ?state=active (дуусаагүй) | finished (дууссан) | all
def admin_events(request):
    if request.method != 'GET':
        response = JsonResponse({'message': 'GET хүсэлт илгээнэ үү.'}, status=405)
        response['Allow'] = 'GET'
        return response

    _, denied = admin_session(request)
    if denied:
        return denied

    state = request.GET.get('state', 'all')
    now = timezone.now()
    events = (
        Event.objects
        .select_related('baiguullagiindugaar__owner')
        .annotate(participant_count=Count(
            'registrations', filter=Q(registrations__status_id='registered'),
        ))
    )

    if state == 'active':
        events = events.filter(duusah_ognoo__gt=now)
    elif state == 'finished':
        events = events.filter(duusah_ognoo__lte=now)
    elif state != 'all':
        return JsonResponse({'message': 'Төлөв буруу байна.'}, status=400)

    rows = []
    for item in events.order_by('-ehleh_ognoo')[:500]:
        owner = item.baiguullagiindugaar.owner
        rows.append({
            'id': item.pk,
            'title': item.garchig,
            'organization': item.baiguullagiindugaar_id,
            'organization_name': item.baiguullagiindugaar.name,
            'organizer_type': owner.account_type if owner else '',
            'organizer_email': owner.email if owner else '',
            'category': item.angilaliindugaar_id,
            'status': item.tulwiindugaar_id,
            'location': item.bairshil,
            'starts_at': item.ehleh_ognoo.isoformat(),
            'ends_at': item.duusah_ognoo.isoformat(),
            'capacity': item.oroltsohchdiin_too,
            'participant_count': item.participant_count,
            'is_finished': item.duusah_ognoo <= now,
        })

    return JsonResponse({'events': rows})
