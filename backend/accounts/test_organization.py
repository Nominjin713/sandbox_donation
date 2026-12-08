"""Байгууллагаар бүртгүүлэх хүсэлт ба админы шийдвэрийн тестүүд."""
import json
import re

from django.core import mail
from django.core.cache import cache
from django.test import TestCase

from .models import OrganizationRequest, User


class OrganizationRequestTests(TestCase):
    def setUp(self):
        cache.clear()
        self.individual = {
            'name': 'Болд',
            'email': 'bold@example.com',
            'password': 'Strong!Pass483',
        }
        self.organization = {
            'name': 'Сараа',
            'email': 'saraa@example.com',
            'password': 'Strong!Pass483',
            'account_type': 'organization',
            'org_name': 'Ногоон Алхам ТББ',
            'registry_number': '9876543',
            'org_description': 'Мод тарих аян зохион байгуулдаг.',
        }

    def post(self, route, data, token=None):
        headers = {'HTTP_AUTHORIZATION': f'Bearer {token}'} if token else {}
        return self.client.post(
            route, json.dumps(data), content_type='application/json', **headers,
        )

    def register_and_verify(self, data):
        """Бүртгүүлээд имэйлийн кодоор баталгаажуулж, session буцаана."""
        created = self.post('/auth/register', data)
        self.assertEqual(created.status_code, 201)

        code = re.search(r'\b[0-9]{6}\b', mail.outbox[-1].body).group()
        verified = self.post(
            '/auth/verify-email', {'email': data['email'], 'code': code},
        )
        self.assertEqual(verified.status_code, 200)
        return created.json(), verified.json()

    def make_admin(self, email):
        user = User.objects.get(email=email)
        user.is_staff = True
        user.save(update_fields=['is_staff'])
        return user

    def test_individual_registration_creates_no_request(self):
        created, verified = self.register_and_verify(self.individual)

        self.assertFalse(created['organization_pending'])
        self.assertEqual(OrganizationRequest.objects.count(), 0)
        self.assertEqual(verified['user']['account_type'], 'individual')
        self.assertEqual(verified['user']['organization_status'], '')
        self.assertFalse(verified['user']['is_admin'])

    def test_organization_registration_waits_for_approval(self):
        created, verified = self.register_and_verify(self.organization)

        self.assertTrue(created['organization_pending'])

        # Зөвшөөрөгдтөл хувь хүн хэвээр, гэхдээ төлөв нь pending.
        self.assertEqual(verified['user']['account_type'], 'individual')
        self.assertEqual(verified['user']['organization_status'], 'pending')

        application = OrganizationRequest.objects.get()
        self.assertEqual(application.org_name, 'Ногоон Алхам ТББ')
        self.assertEqual(application.registry_number, '9876543')
        self.assertEqual(application.status, 'pending')

    def test_organization_registration_validates_its_fields(self):
        missing = {**self.organization}
        del missing['registry_number']
        self.assertEqual(self.post('/auth/register', missing).status_code, 400)

        bad_registry = {**self.organization, 'registry_number': '98-765!'}
        self.assertEqual(
            self.post('/auth/register', bad_registry).status_code, 400,
        )

        self.assertEqual(User.objects.count(), 0)
        self.assertEqual(OrganizationRequest.objects.count(), 0)

    def test_only_admins_reach_the_review_endpoints(self):
        _, verified = self.register_and_verify(self.organization)
        token = verified['token']

        self.assertEqual(
            self.client.get('/admin-api/organization-requests').status_code, 401,
        )
        self.assertEqual(
            self.client.get(
                '/admin-api/organization-requests',
                HTTP_AUTHORIZATION=f'Bearer {token}',
            ).status_code,
            403,
        )

    def test_admin_approval_turns_the_user_into_an_organization(self):
        _, applicant = self.register_and_verify(self.organization)
        _, admin = self.register_and_verify(self.individual)
        self.make_admin(self.individual['email'])

        admin_token = admin['token']
        listed = self.client.get(
            '/admin-api/organization-requests',
            HTTP_AUTHORIZATION=f'Bearer {admin_token}',
        )
        self.assertEqual(listed.status_code, 200)

        requests = listed.json()['requests']
        self.assertEqual(len(requests), 1)
        self.assertEqual(requests[0]['org_name'], 'Ногоон Алхам ТББ')
        self.assertEqual(requests[0]['user_email'], 'saraa@example.com')

        reviewed = self.post(
            '/admin-api/organization-requests/review',
            {'request_id': requests[0]['id'], 'approve': True, 'note': 'Болно'},
            token=admin_token,
        )
        self.assertEqual(reviewed.status_code, 200)
        self.assertEqual(reviewed.json()['request']['status'], 'approved')

        applicant_user = User.objects.get(email=self.organization['email'])
        self.assertEqual(applicant_user.account_type, 'organization')

        # Хүсэлт гаргасан хэрэглэгчийн /auth/me одоо байгууллага гэж хариулна.
        me = self.client.get(
            '/auth/me', HTTP_AUTHORIZATION=f'Bearer {applicant["token"]}',
        )
        self.assertEqual(me.json()['user']['account_type'], 'organization')
        self.assertEqual(me.json()['user']['organization_status'], 'approved')

        # Нэг хүсэлтийг хоёр дахин шийдэхгүй.
        again = self.post(
            '/admin-api/organization-requests/review',
            {'request_id': requests[0]['id'], 'approve': True},
            token=admin_token,
        )
        self.assertEqual(again.status_code, 409)

    def test_admin_rejection_leaves_the_user_as_an_individual(self):
        _, applicant = self.register_and_verify(self.organization)
        _, admin = self.register_and_verify(self.individual)
        self.make_admin(self.individual['email'])

        application = OrganizationRequest.objects.get()
        rejected = self.post(
            '/admin-api/organization-requests/review',
            {
                'request_id': application.pk,
                'approve': False,
                'note': 'Бүртгэлийн дугаар таарахгүй байна.',
            },
            token=admin['token'],
        )
        self.assertEqual(rejected.status_code, 200)
        self.assertEqual(rejected.json()['request']['status'], 'rejected')

        applicant_user = User.objects.get(email=self.organization['email'])
        self.assertEqual(applicant_user.account_type, 'individual')

        me = self.client.get(
            '/auth/me', HTTP_AUTHORIZATION=f'Bearer {applicant["token"]}',
        )
        self.assertEqual(me.json()['user']['organization_status'], 'rejected')


class AdminAccessTests(TestCase):
    """Админаар нэвтрэх, хэрэглэгч/үйл ажиллагааны жагсаалт харах."""

    def setUp(self):
        cache.clear()

    def post(self, route, data):
        return self.client.post(
            route, json.dumps(data), content_type='application/json',
        )

    def seed_admin(self):
        from django.core.management import call_command
        call_command('seed_admin', verbosity=0)

    def login_admin(self):
        self.seed_admin()
        result = self.post(
            '/auth/login', {'email': 'admin', 'password': 'admin0713'},
        )
        self.assertEqual(result.status_code, 200)
        return result.json()

    def test_admin_logs_in_with_its_username(self):
        body = self.login_admin()

        self.assertTrue(body['user']['is_admin'])
        self.assertEqual(body['user']['email'], 'admin@admin.local')

        # Буруу нууц үг нэвтрүүлэхгүй.
        self.assertEqual(
            self.post('/auth/login', {
                'email': 'admin', 'password': 'wrongpass1234',
            }).status_code,
            401,
        )

    def test_seed_admin_is_repeatable(self):
        self.seed_admin()
        self.seed_admin()
        self.assertEqual(User.objects.filter(username='admin').count(), 1)

    def test_admin_sees_users_split_by_type(self):
        token = self.login_admin()['token']
        headers = {'HTTP_AUTHORIZATION': f'Bearer {token}'}

        User.objects.create(
            username='org-user', email='org@example.com', name='Ногоон',
            account_type='organization', email_verified=True,
        )

        everyone = self.client.get('/admin-api/users', **headers).json()['users']
        self.assertEqual(len(everyone), 2)

        organizations = self.client.get(
            '/admin-api/users?type=organization', **headers,
        ).json()['users']
        self.assertEqual(len(organizations), 1)
        self.assertEqual(organizations[0]['email'], 'org@example.com')

        individuals = self.client.get(
            '/admin-api/users?type=individual', **headers,
        ).json()['users']
        self.assertEqual([row['email'] for row in individuals],
                         ['admin@admin.local'])

    def test_admin_sees_finished_and_unfinished_events(self):
        from datetime import timedelta

        from django.utils import timezone

        from events.models import Category, Event, EventStatus, Organization

        token = self.login_admin()['token']
        headers = {'HTTP_AUTHORIZATION': f'Bearer {token}'}

        owner = User.objects.get(username='admin')
        organization = Organization.objects.create(
            id='org-1', owner=owner, name='Ногоон Алхам',
        )
        # Эдгээр лавлах мөрүүдийг migration аль хэдийн үүсгэсэн байж болно.
        Category.objects.get_or_create(
            id='environment', defaults={'name': 'Байгаль орчин'},
        )
        EventStatus.objects.get_or_create(
            id='open', defaults={'name': 'Нээлттэй'},
        )

        now = timezone.now()
        Event.objects.create(
            argahemjeeniidugaar='e-active', baiguullagiindugaar=organization,
            angilaliindugaar_id='environment', tulwiindugaar_id='open',
            garchig='Үргэлжилж буй', bairshil='УБ',
            ehleh_ognoo=now - timedelta(days=1),
            duusah_ognoo=now + timedelta(days=1), oroltsohchdiin_too=10,
        )
        Event.objects.create(
            argahemjeeniidugaar='e-done', baiguullagiindugaar=organization,
            angilaliindugaar_id='environment', tulwiindugaar_id='open',
            garchig='Дууссан', bairshil='УБ',
            ehleh_ognoo=now - timedelta(days=5),
            duusah_ognoo=now - timedelta(days=4), oroltsohchdiin_too=10,
        )

        active = self.client.get(
            '/admin-api/events?state=active', **headers,
        ).json()['events']
        self.assertEqual([row['id'] for row in active], ['e-active'])
        self.assertFalse(active[0]['is_finished'])
        self.assertEqual(active[0]['organization_name'], 'Ногоон Алхам')

        finished = self.client.get(
            '/admin-api/events?state=finished', **headers,
        ).json()['events']
        self.assertEqual([row['id'] for row in finished], ['e-done'])
        self.assertTrue(finished[0]['is_finished'])

        everything = self.client.get(
            '/admin-api/events', **headers,
        ).json()['events']
        self.assertEqual(len(everything), 2)

    def test_non_admins_are_refused(self):
        self.seed_admin()
        stranger = User.objects.create(
            username='bold', email='bold@example.com', name='Болд',
            email_verified=True,
        )
        stranger.set_password('Strong!Pass483')
        stranger.save()

        token = self.post('/auth/login', {
            'email': 'bold@example.com', 'password': 'Strong!Pass483',
        }).json()['token']
        headers = {'HTTP_AUTHORIZATION': f'Bearer {token}'}

        self.assertEqual(
            self.client.get('/admin-api/users', **headers).status_code, 403,
        )
        self.assertEqual(
            self.client.get('/admin-api/events', **headers).status_code, 403,
        )
        self.assertEqual(self.client.get('/admin-api/events').status_code, 401)


class SuperuserFrontendLoginTests(TestCase):
    """Django-гийн createsuperuser-ээр үүсгэсэн админ frontend рүү нэвтэрнэ."""

    def setUp(self):
        cache.clear()

    def post(self, route, data):
        return self.client.post(
            route, json.dumps(data), content_type='application/json',
        )

    def test_superuser_logs_in_without_email_verification(self):
        User.objects.create_superuser(
            username='root', email='root@example.com', password='Strong!Pass483',
        )
        # createsuperuser нь имэйл баталгаажуулалт хийдэггүй.
        self.assertFalse(User.objects.get(username='root').email_verified)

        result = self.post(
            '/auth/login', {'email': 'root', 'password': 'Strong!Pass483'},
        )
        self.assertEqual(result.status_code, 200)
        self.assertTrue(result.json()['user']['is_admin'])

    def test_ordinary_users_still_must_verify(self):
        user = User.objects.create(
            username='bold', email='bold@example.com', name='Болд',
        )
        user.set_password('Strong!Pass483')
        user.save()

        result = self.post(
            '/auth/login',
            {'email': 'bold@example.com', 'password': 'Strong!Pass483'},
        )
        self.assertEqual(result.status_code, 403)
        self.assertTrue(result.json()['verification_required'])
