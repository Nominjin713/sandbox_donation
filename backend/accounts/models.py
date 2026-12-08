from django.contrib.auth.models import AbstractUser
from django.db import models
from django.conf import settings


class User(AbstractUser):
    # ШИНЭ: хувь хүн / байгууллага гэж ялгана. Байгууллага болох нь admin
    # зөвшөөрснөөр л олгогдоно, бүртгэл дээр өөрөө сонгосноор биш.
    INDIVIDUAL = 'individual'
    ORGANIZATION = 'organization'
    ACCOUNT_TYPES = (
        (INDIVIDUAL, 'Хувь хүн'),
        (ORGANIZATION, 'Байгууллага'),
    )

    email = models.EmailField(unique=True)
    name = models.CharField(max_length=100)
    phone = models.CharField(max_length=30, blank=True)
    birth_date = models.DateField(null=True, blank=True)
    account_type = models.CharField(
        max_length=20, choices=ACCOUNT_TYPES, default=INDIVIDUAL,
    )
    # ШИНЭ: Supabase Auth дахь хэрэглэгчийн UUID. Supabase-ээр нэвтэрсэн
    # хэрэглэгчдэд л бөглөгдөнө; хуучин бүртгэлүүд хоосон үлдэнэ.
    supabase_id = models.CharField(
        max_length=64, blank=True, default='', db_index=True,
    )
    email_verified = models.BooleanField(default=False)
    verification_digest = models.CharField(max_length=64, blank=True)
    verification_expires_at = models.DateTimeField(null=True, blank=True)
    verification_sent_at = models.DateTimeField(null=True, blank=True)
    verification_attempts = models.PositiveSmallIntegerField(default=0)
    reset_digest = models.CharField(max_length=64, blank=True)
    reset_expires_at = models.DateTimeField(null=True, blank=True)
    reset_sent_at = models.DateTimeField(null=True, blank=True)
    reset_attempts = models.PositiveSmallIntegerField(default=0)


class AuthToken(models.Model):
    digest = models.CharField(max_length=64, unique=True)
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    expires_at = models.DateTimeField()


# ШИНЭ: байгууллагаар бүртгүүлэх хүсэлт. Хэрэглэгч хүсэлт илгээнэ, admin
# хянаж зөвшөөрснөөр л User.account_type = 'organization' болно.
class OrganizationRequest(models.Model):
    PENDING = 'pending'
    APPROVED = 'approved'
    REJECTED = 'rejected'
    STATUSES = (
        (PENDING, 'Хүлээгдэж байна'),
        (APPROVED, 'Зөвшөөрсөн'),
        (REJECTED, 'Татгалзсан'),
    )

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE,
        related_name='organization_requests',
    )
    org_name = models.CharField(max_length=200)
    registry_number = models.CharField(max_length=20)
    description = models.TextField(blank=True)
    status = models.CharField(max_length=20, choices=STATUSES, default=PENDING)
    review_note = models.TextField(blank=True)
    reviewed_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL,
        null=True, blank=True, related_name='reviewed_organization_requests',
    )
    reviewed_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ('-created_at',)
        constraints = [
            # Нэг хэрэглэгчид нэг л хүлээгдэж буй хүсэлт байна.
            models.UniqueConstraint(
                fields=['user'],
                condition=models.Q(status='pending'),
                name='unique_pending_organization_request',
            ),
        ]
        indexes = [models.Index(fields=['status', '-created_at'])]

    def __str__(self):
        return f'{self.org_name} ({self.status})'
