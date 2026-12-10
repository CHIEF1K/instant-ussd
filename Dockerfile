# syntax=docker/dockerfile:1

# =============================================================================
# This file builds the Laravel USSD app two ways:
#   1. "baseline"   - a big, simple image (the "before" version)
#   2. "production" - a small, safe image  (the "after" version)
# Both use Apache, so their sizes can be compared fairly.
# =============================================================================

# Step 1: The app needs PHP 8.1 or newer, so 8.2 is used.
ARG PHP_VERSION=8.2

# =============================================================================
# PART 1: "base" - the shared setup both builds start from
# =============================================================================
FROM php:${PHP_VERSION}-apache AS base

# Step 2: Here Docker installs the PHP tools the app needs
# (text handling, web requests, database) and the zip tools Composer
# uses to download packages. The cleanup at the end keeps it small.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        unzip \
        libcurl4-openssl-dev \
        libonig-dev \
        libzip-dev \
    && docker-php-ext-install -j"$(nproc)" mbstring curl pdo_mysql zip \
    && a2enmod rewrite \
    && rm -rf /var/lib/apt/lists/*

# Step 3: Here Apache is told to serve the app from the "public"
# folder, because that is the only folder that should face the web.
# Laravel's own .htaccess file takes over from there.
RUN sed -ri 's!^(\s*DocumentRoot).*!\1 /var/www/html/public!' /etc/apache2/sites-available/000-default.conf \
    && printf '<Directory /var/www/html/public>\n    AllowOverride All\n    Require all granted\n</Directory>\n' \
        > /etc/apache2/conf-available/laravel.conf \
    && a2enconf laravel

# Step 4: Here Composer (the PHP package installer) is copied in.
COPY --from=composer:2 /usr/bin/composer /usr/bin/composer

# Step 5: Everything after this runs in this folder.
WORKDIR /var/www/html

# =============================================================================
# PART 2: "baseline" - the big "before" image
# It installs everything, including developer tools, and runs as root.
# =============================================================================
FROM base AS baseline

# Step 6: Here the project files are copied in.
# The .dockerignore file keeps .env (secrets) and vendor out.
COPY . .

# Step 7: Here Composer installs ALL packages, including the
# developer ones (PHPUnit, Pint, and friends). That is what makes
# this image big. The permissions are then fixed so Apache can
# read the code, and Laravel's writing folders are handed to
# the web user.
RUN composer install --no-interaction --no-progress --prefer-dist \
    && chmod -R a+rX /var/www/html \
    && mkdir -p storage/framework/cache/data storage/framework/sessions \
        storage/framework/testing storage/framework/views storage/logs \
        bootstrap/cache \
    && chown -R www-data:www-data storage bootstrap/cache

# Step 8: Here port 80 is opened and Apache is started.
# This image is about 890 MB.
EXPOSE 80
CMD ["apache2-foreground"]

# =============================================================================
# PART 3: "builder" - a temporary stage that prepares the slim app files.
# It is never shipped by itself; the production image copies from it.
# =============================================================================
FROM base AS builder

# Step 9: Here the project files are copied in again.
COPY . .

# Step 10: Here Composer installs ONLY what the app needs to run -
# no developer tools. The routes are pre-built so the app starts
# faster, the test files are thrown away, and permissions
# are fixed as before.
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

# =============================================================================
# PART 4: "production" - the small, safe final image.
# It starts from a much smaller system instead of the big PHP image,
# then installs only Apache and PHP from Debian.
# =============================================================================
FROM debian:bookworm-slim AS production

# Step 11: This stops installers from asking questions during the build.
ENV DEBIAN_FRONTEND=noninteractive

# Step 12: Here Apache and PHP 8.2 are installed from Debian itself.
# Only the running parts come in - no compilers, no manuals.
# This is where most of the size saving happens.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        apache2 \
        libapache2-mod-php8.2 \
        php8.2-mbstring \
        php8.2-curl \
        php8.2-mysql \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/* /usr/share/doc/* /usr/share/man/* /usr/share/lintian/*

# Step 13: Here Apache is set up: it serves the "public" folder and
# listens on port 8080. Port 8080 is used instead of 80 because the
# image runs as a normal user, and normal users may not use port 80.
# The web user is also given the folders Apache writes to.
RUN sed -ri 's!/var/www/html!/var/www/html/public!g' /etc/apache2/sites-available/000-default.conf \
    && a2enmod rewrite \
    && sed -i 's/^Listen 80$/Listen 8080/' /etc/apache2/ports.conf \
    && sed -i 's/<VirtualHost \*:80>/<VirtualHost *:8080>/' /etc/apache2/sites-available/000-default.conf \
    && sed -ri 's!^[[:space:]]*ErrorLog .*!    ErrorLog /proc/self/fd/2!; s!^[[:space:]]*CustomLog .*!    CustomLog /proc/self/fd/1 combined!' /etc/apache2/sites-available/000-default.conf \
    && sed -ri 's!^[[:space:]]*ErrorLog .*!ErrorLog /proc/self/fd/2!' /etc/apache2/apache2.conf \
    && a2disconf other-vhosts-access-log \
    && printf 'opcache.lockfile_path=/var/run/apache2\n' > /etc/php/8.2/apache2/conf.d/99-z-opcache-lock.ini \
    && rm -rf /var/lock/apache2 \
    && ln -s /var/run/apache2 /var/lock/apache2 \
    && chown -R www-data:www-data /var/run/apache2 /var/log/apache2 /var/www/html

# Step 14: Here Laravel's .htaccess file is allowed to handle URLs.
RUN printf '<Directory /var/www/html/public>\n    AllowOverride All\n</Directory>\n' \
        > /etc/apache2/conf-available/laravel.conf \
    && a2enconf laravel

# Step 15: Here safe settings are set inside the image.
# No passwords or secrets go here - those are given when the
# container is started.
ENV APP_ENV=production \
    APP_DEBUG=false \
    LOG_CHANNEL=stderr

# Step 16: Here the slim app files are copied in from the builder,
# already owned by the web user.
WORKDIR /var/www/html
COPY --from=builder --chown=www-data:www-data /var/www/html /var/www/html

# Step 17: From this point on, everything runs as "www-data",
# a normal user - not root. If someone breaks into the app, they
# get a limited user, not the machine's administrator.
USER www-data

# Step 18: Here port 8080 is opened and Apache is started.
# (Debian's shell doesn't know the word "source", so "." is used
# instead to load Apache's settings.)
EXPOSE 8080
CMD ["/bin/sh", "-c", ". /etc/apache2/envvars && exec /usr/sbin/apache2 -DFOREGROUND"]
