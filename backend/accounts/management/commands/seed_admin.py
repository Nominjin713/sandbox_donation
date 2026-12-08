"""Админ хэрэглэгчийг үүсгэх / шинэчлэх команд.

    python manage.py seed_admin

Анхдагчаар хэрэглэгчийн нэр 'admin', нууц үг 'admin0713'. Эдгээрийг
ADMIN_USERNAME, ADMIN_PASSWORD, ADMIN_EMAIL орчны хувьсагчаар солино.
Нийтэд нээлттэй сервер дээр заавал хүчтэй нууц үг тохируулна уу.
"""
import os

from django.core.management.base import BaseCommand
from django.db import transaction

from accounts.models import User

DEFAULT_USERNAME = 'admin'
DEFAULT_PASSWORD = 'admin0713'
DEFAULT_EMAIL = 'admin@admin.local'


class Command(BaseCommand):
    help = 'Админ эрхтэй хэрэглэгч үүсгэнэ (байхгүй бол) эсвэл шинэчилнэ.'

    def add_arguments(self, parser):
        parser.add_argument('--username', default=None)
        parser.add_argument('--password', default=None)
        parser.add_argument('--email', default=None)

    @transaction.atomic
    def handle(self, *args, **options):
        username = (
            options['username'] or os.environ.get('ADMIN_USERNAME')
            or DEFAULT_USERNAME
        )
        password = (
            options['password'] or os.environ.get('ADMIN_PASSWORD')
            or DEFAULT_PASSWORD
        )
        email = (
            options['email'] or os.environ.get('ADMIN_EMAIL') or DEFAULT_EMAIL
        ).strip().lower()

        user = (
            User.objects.filter(username__iexact=username).first()
            or User.objects.filter(email__iexact=email).first()
        )
        created = user is None
        if created:
            user = User(username=username, email=email)

        user.username = username
        user.email = email
        user.name = user.name or 'Админ'
        user.is_staff = True
        user.is_superuser = True
        # Админ имэйлээр баталгаажуулах шаардлагагүй — шууд нэвтэрнэ.
        user.email_verified = True
        user.set_password(password)
        user.save()

        if not options.get('verbosity', 1):
            return

        self.stdout.write(self.style.SUCCESS(
            f'Admin {"created" if created else "updated"}: {username}'
        ))
        if password == DEFAULT_PASSWORD:
            self.stdout.write(self.style.WARNING(
                'Using the default password. Set ADMIN_PASSWORD before '
                'exposing this server publicly.'
            ))
