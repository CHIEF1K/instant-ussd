<?php

namespace Tests\Feature;

// use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class ExampleTest extends TestCase
{
    /**
     * A basic test example.
     */
    public function test_the_application_returns_not_found_for_the_unrouted_homepage(): void
    {
        $response = $this->get('/');

        $response->assertNotFound();
    }
}
