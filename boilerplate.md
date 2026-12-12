# CI boilerplate reference


## Laravel test setup

Source: GitHub's official Laravel workflow starter: https://github.com/actions/starter-workflows/blob/main/ci/laravel.yml

The boilerplate below is adapted for this app's PHP 8.2 version and test commands.

```yaml
name: Laravel

on:
  pull_request:
  push:
    branches: [master]
  
jobs:
  test:
    runs-on: ubuntu-latest
    timeout-minutes: 10
    steps:
      - uses: actions/checkout@v4
      - uses: shivammathur/setup-php@v2
        with:
          php-version: '8.2'
          extensions: mbstring, curl, zip, pdo_mysql, dom
          coverage: none
      - run: composer install --no-interaction --no-progress --prefer-dist
      - run: vendor/bin/pint --test
      - run: vendor/bin/phpunit
```

## Docker Hub publish steps

Source: Docker's official GitHub Actions guide: https://docs.docker.com/build/ci/github-actions/test-before-push/

This follows Docker's login, Buildx, and build-push pattern. Action versions and secret names below match the project's existing workflow setup.

```yaml
- uses: docker/setup-buildx-action@v3
- uses: docker/login-action@v3
  with:
    username: ${{ secrets.DOCKER_USERNAME }}
    password: ${{ secrets.DOCKER_PASSWORD }}
- uses: docker/build-push-action@v5
  with:
    context: .
    target: production
    push: true
    tags: |
      ${{ secrets.DOCKER_USERNAME }}/ussd:latest
      ${{ secrets.DOCKER_USERNAME }}/ussd:${{ github.sha }}
    cache-from: type=gha
    cache-to: type=gha,mode=max
```
