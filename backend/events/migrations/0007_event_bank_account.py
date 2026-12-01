from django.db import migrations, models


class Migration(migrations.Migration):

    dependencies = [
        ('events', '0006_eventcomment_parent_eventcomment_zurag_and_more'),
    ]

    operations = [
        migrations.AddField(
            model_name='event',
            name='bank_name',
            field=models.CharField(blank=True, default='', max_length=100, verbose_name='Банк'),
        ),
        migrations.AddField(
            model_name='event',
            name='bank_account',
            field=models.CharField(blank=True, default='', max_length=30, verbose_name='Дансны дугаар'),
        ),
        migrations.AddField(
            model_name='event',
            name='bank_holder',
            field=models.CharField(blank=True, default='', max_length=100, verbose_name='Данс эзэмшигч'),
        ),
    ]
