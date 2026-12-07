# syntax=docker/dockerfile:1

# This Dockerfile builds the Laravel USSD app two ways:
# - baseline: full image with all dev tools (~890 MB)
# - production: slim, optimized image for deployment (~367 MB)
# We compare them to enforce a 30% size reduction.

ARG PHP_VERSION=8.2

# Base stage: shared setup for both builds
# Install PHP extensions, enable Apache rewrite, add Composer
FROM php:${PHP_VERSION}-apache AS base

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        unzip \
        libcurl4-openssl-dev \
        libonig-dev \
        libzip-dev \
    && docker-php-ext-install -j"$(nproc)" mbstring curl pdo_mysql zip \
    && a2enmod rewrite \
    && rm -rf /var/lib/apt/lists/*

# Configure Apache to serve Laravel's public folder only
RUN sed -ri 's!^(\s*DocumentRoot).*!\1 /var/www/html/public!' /etc/apache2/sites-available/000-default.conf \
    && printf '<Directory /var/www/html/public>\n    AllowOverride All\n    Require all granted\n</Directory>\n' \
        > /etc/apache2/conf-available/laravel.conf \
    && a2enconf laravel

COPY --from=composer:2 /usr/bin/composer /usr/bin/composer

WORKDIR /var/www/html

# Baseline: the big reference image
# Includes all dev dependencies so we have something to compare against
FROM base AS baseline

COPY . .

RUN composer install --no-interaction --no-progress --prefer-dist \
    && chmod -R a+rX /var/www/html \
    && mkdir -p storage/framework/cache/data storage/framework/sessions \
        storage/framework/testing storage/framework/views storage/logs \
        bootstrap/cache \
    && chown -R www-data:www-data storage bootstrap/cache

EXPOSE 80
CMD ["apache2-foreground"]

# Builder: temporary stage that prepares the slim app
# Installs only production dependencies, pre-caches routes, removes tests
FROM base AS builder

COPY . .

RUN composer install \
        --no-dev \
        --no-interaction \
        --no-progress \
        --prefer-dist \
        --optimize-autoloader \
    && php artisan route:cache \
    && rm -rf tests \
    && chmod -R a+rX /var/www/html \
    && mkdir -p storage/framework/cache/data storage/framework/sessions \
        storage/framework/testing storage/framework/views storage/logs \
        bootstrap/cache \
    && chown -R www-data:www-data storage bootstrap/cache

# Production: the final slim image
# Starts from slim Debian, installs only Apache and PHP runtime
# No build tools, no compilers, no dev dependencies
FROM debian:bookworm-slim AS production

ENV DEBIAN_FRONTEND=noninteractive

# Install only runtime dependencies
# Skip docs and man pages to keep size down
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        apache2 \
        libapache2-mod-php8.2 \
        php8.2-mbstring \
        php8.2-curl \
        php8.2-mysql \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/* /usr/share/doc/* /usr/share/man/* /usr/share/lintian/*

# Reconfigure Apache for port 8080 (non-root can't use port 80)
# Point to public folder and ensure www-data owns the runtime dirs
RUN sed -ri 's!/var/www/html!/var/www/html/public!g' /etc/apache2/sites-available/000-default.conf \
    && a2enmod rewrite \
    && sed -i 's/^Listen 80$/Listen 8080/' /etc/apache2/ports.conf \
    && sed -i 's/<VirtualHost \*:80>/<VirtualHost *:8080>/' /etc/apache2/sites-available/000-default.conf \
    && chown -R www-data:www-data /var/run/apache2 /var/log/apache2 /var/www/html

# Enable Laravel's URL routing
RUN printf '<Directory /var/www/html/public>\n    AllowOverride All\n</Directory>\n' \
        > /etc/apache2/conf-available/laravel.conf \
    && a2enconf laravel

# Production environment settings
ENV APP_ENV=production \
    APP_DEBUG=false \
    LOG_CHANNEL=stderr

WORKDIR /var/www/html

# Copy the slim app from builder (no dev dependencies)
COPY --from=builder --chown=www-data:www-data /var/www/html /var/www/html

# Run as non-root for security
# If the app gets hacked, attacker gets limited user, not root
USER www-data

EXPOSE 8080
CMD ["/bin/sh", "-c", ". /etc/apache2/envvars && exec /usr/sbin/apache2 -DFOREGROUND"]
