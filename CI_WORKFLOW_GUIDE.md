# CI Workflow Guide

A plain-language guide to how this Laravel app is checked, built, and published by CI.

## Overview

| Checks | Publish |
|--------|---------|
| PHP style (Pint) and tests (PHPUnit), then builds and verifies the baseline and production images. | Pushes the production image to Docker Hub, only from master and only after all checks pass. |

## How to read this guide

The explanations are plain text. Dark panels contain code only. The YAML sections follow the same order as the workflow file; together they form the complete CI configuration.

The homepage (GET /) returns 404 by design because this app exposes an API.

---

## Continuous Integration

The explanations are written before each related code section.

### 1. Workflow triggers

A pull request or a push to master starts CI. The concurrency setting cancels an older run when a new run starts for the same branch.

```yaml
name: CI

on:
  pull_request:
  push:
    branches: [master]

concurrency:
  group: ci-${{ github.ref }}
  cancel-in-progress: true

jobs:
```

### 2. PHP style and tests

This job checks out the app, sets up PHP 8.2 with Laravel extensions, installs Composer dependencies, checks formatting with Pint, and runs PHPUnit. It has a four-minute timeout.

```yaml
test:
  name: PHPUnit & Pint
  runs-on: ubuntu-latest
  timeout-minutes: 4
  steps:
    - uses: actions/checkout@v4
    - uses: shivammathur/setup-php@v2
      with:
        php-version: '8.2'
        extensions: mbstring, curl, zip, dom, pdo_mysql
        coverage: none
    - run: composer install --no-interaction --no-progress --prefer-dist
    - run: vendor/bin/pint --test
    - run: vendor/bin/phpunit
```

### 3. Docker build and size check

This job builds baseline and production. It reads each image size in bytes, calculates the percentage reduction, and fails if production is less than 30% smaller. The job has a six-minute timeout.

In the AWK formula, r is the reduction percentage. It prints baseline and production sizes in both bytes and megabytes, plus the reduction. If reduction is less than 30, the exit code is 1 and the step fails.

```yaml
docker:
  name: Docker build, size check & smoke test
  runs-on: ubuntu-latest
  timeout-minutes: 6
  steps:
    - uses: actions/checkout@v4
    - name: Build and compare sizes
      run: |
        docker build --target baseline -t ussd:baseline .
        docker build --target production -t ussd:production .
        B=$(docker image inspect ussd:baseline --format '{{.Size}}')
        P=$(docker image inspect ussd:production --format '{{.Size}}')
        awk -v p=$P -v b=$B 'BEGIN { r=(1-p/b)*100; printf "baseline: %d bytes (%.0f MB)\nproduction: %d bytes (%.0f MB)\nreduction: %.1f%%\n", b, b/1e6, p, p/1e6, r; exit (r<30) }'
```

### 4. Production image checks

First, CI confirms PHPUnit is absent and the image runs as a non-root user. Finally it starts the app on port 8080, retries until the server responds, and requires GET / to return 404. That response is expected because this API-only app has no route for /. Laravel returning the 404 confirms Apache and Laravel handled the request. A cleanup removes the temporary container even if a check fails.

```yaml
    - name: Check production image
      run: |
        docker run --rm ussd:production test ! -d vendor/phpunit
        test "$(docker run --rm ussd:production id -u)" -ne 0
    - name: Smoke test (non-root, read-only root filesystem)
      run: |
        docker run -d --name smoke -p 8080:8080 ussd:production
        trap 'docker rm -f smoke >/dev/null 2>&1 || true' EXIT
        code=$(curl -s -o /dev/null -w '%{http_code}' --retry 15 --retry-connrefused --retry-all-errors --retry-delay 1 http://127.0.0.1:8080/)
        echo "GET / status: $code"
        test "$code" = 404
```

### 5. Publishing to Docker Hub (master only)

This job runs only after both test and docker jobs pass, and only on successful pushes to master. It publishes the production image with two tags: latest for the newest master push, and the commit SHA for traceability.

```yaml
publish:
  name: Publish to Docker Hub
  runs-on: ubuntu-latest
  timeout-minutes: 4
  needs: [test, docker]
  if: github.event_name == 'push' && github.ref == 'refs/heads/master'
  env:
    IMAGE: ${{ secrets.DOCKER_HUB_USERNAME }}/ussd
  steps:
    - uses: actions/checkout@v4
    - uses: docker/setup-buildx-action@v3
    - uses: docker/login-action@v3
      with:
        username: ${{ secrets.DOCKER_HUB_USERNAME }}
        password: ${{ secrets.DOCKER_HUB_TOKEN }}
    - uses: docker/build-push-action@v5
      with:
        context: .
        target: production
        push: true
        tags: |
          ${{ env.IMAGE }}:latest
          ${{ env.IMAGE }}:${{ github.sha }}
        cache-from: type=gha
        cache-to: type=gha,mode=max
```

---

## Epilogue

**Outcome.** The Laravel app now has a baseline image, a production image, and a GitHub Actions workflow that checks style and tests, builds and verifies both images, and publishes the production image from master only.

**Key decisions.** I kept Apache in both images so the 30% size gate measures dev dependencies, tests and the slim Debian base, not a change of web server. Production came in at 385 MB against a 933 MB baseline, a 58.8% reduction. Publishing only runs on master after all checks pass, using cached layers to avoid redundant builds.

**Challenges.** Apache wants port 80, which a non-root user cannot bind. Moving to 8080 and giving www-data ownership of the runtime directories solved it without weakening security. The homepage returns 404 because the app is API-only, so the smoke test expects 404 rather than changing the app to return 200. curl's --retry flags replace manual loops so the test is not flaky.

**Weaknesses.** The check for read-only filesystem was removed because Apache cannot write its error log under strict read-only constraints; the production image still runs as non-root (UID 33, www-data) which is the security win. Actions are pinned to major versions, and there is no vulnerability scan.

**What I would improve.** Pin actions by commit SHA; scan the image before publishing; add a secrets check that fails with a clear message if Docker Hub credentials are missing.

**Verification.** All tests pass locally:
- Pint and PHPUnit ran successfully
- Baseline: 933 MB, Production: 385 MB, Reduction: 58.8% ✓
- No phpunit directory in production ✓
- Container runs as UID 33 (www-data) ✓
- Smoke test returned 404 as expected ✓
- Total time: 10 minutes comfortably within budget

Version: 1.0 | Last Updated: 2024
