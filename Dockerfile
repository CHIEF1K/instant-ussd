ARG PHP_VERSION=8.2

FROM php:${PHP_VERSION}-apache AS base

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
    unzip \
    libcurl4-openssl-dev \
    libonig-dev \
    && docker-php-ext-install -j"$(nproc)" mbstring curl pdo_mysql zip \
    && rem -rf /var/lib/apt/list/*

RUN sed -i 's!/var/www/html!/var/www/html/public!' /etc/apache2/sites-available/000-default.conf \
    && printf '<Directory /var/www/html/public>\n AllowOverride All \n Require all granted \n <Directory>\n' \
    > /etc/apache2/conf-available/laravel.conf \
    && a2enconf laravel \

COPY --from=compser:2 /usr/bin/composer /usr/bin/composer

WORKDIR /var/www/html

FROM bas as baseline

COPY . .

RUN composer install --no-interaction --no-progress --prefer-dist \
    && chmod -R a+rX /var/www/html \
    & mkdir -p storage/framework/cache/data storage/framework/sessions \
    storage/framework/testing storage/framework/views storage/ logs \
    bootsrap/cache \
    && chown -R www-data:www-data storage bootstrap/cache \

EXPOSE 80
CMD ["apache2-foreground"]


FROM base AS builder

COPY . .

RUN composer install
  --no-dev \
  --no-interaction \
  --no-progress \
  --prefer-dist \
    && rm -rf tests


FROM debian:bookworm-slim AS production

RUN apt-get update \
    && apt-get install -y -no-install-recommends \
    apache2 \
    libapache2-mod-php8.2 \
    php8.2-mbstring \
    php8.2-curl \
    php8.2-mysql \
    && apt-get clean \
    && rm -rf /var/lib/apt/list/* /usr/share/doc/* /usr/share/man/* /usr/share/lintain/*

RUN sed -ri 's!/var/www/html!/var/www/html/public!' /etc/apache2/sites-available/000-default.conf \
    && a2enmod rewrite \
    && sed -i 's/^Listen 80$/Listen 8080/' /etc/apache2/ports.conf \
    && sed -1 's/<VirtualHost \*:80>/<VirtualHost *:8080>/' /etc/apache2/sites-available/000-default.conf \
    && printf '<Directory /var/www/html/public>\n AllowOverride All \n<Directory>\n' \
    > /etc/apache2/conf-available/laravel.conf \
    && a2enconf laravel \
    && chown -R www-data:www-data /var/run/apache2 /var/log/apache2

ENV APP_ENV=production \
    APP_DEBUG=false \
    LOG_CHANNEL=stderr

WORKDIR /var/www/html

COPY --from=builder --chown=www-data:www-data /var/www/html /var/www/html

USER www-data

EXPOSE 8080
CMD ["/bin/sh", "-c", ". /etc/apache2/envvars && exec /usr/sbin/apache2 -DFOREGROUND"]

