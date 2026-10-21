<?php

namespace Tests\Feature;

use App\Models\User;
use Database\Seeders\RoleAndPermissionSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Spatie\Permission\Models\Role;
use Tests\TestCase;

class SeederRoleNormalizationTest extends TestCase
{
    use RefreshDatabase;

    public function test_legacy_capped_roles_are_renamed_when_canonical_missing(): void
    {
        $legacyAdmin = Role::create(['name' => 'Admin', 'guard_name' => 'web']);
        $user = User::factory()->create();
        $user->assignRole($legacyAdmin);

        $this->seed(RoleAndPermissionSeeder::class);

        $this->assertNull(Role::where('name', 'Admin')->first());
        $this->assertNotNull(Role::where('name', 'admin')->first());
        $this->assertTrue($user->fresh()->hasRole('admin'));
    }

    public function test_both_roles_exist_members_are_merged_and_legacy_deleted(): void
    {
        $legacyAdmin = Role::create(['name' => 'Admin', 'guard_name' => 'web']);
        $canonical = Role::create(['name' => 'admin', 'guard_name' => 'web']);

        $legacyUser = User::factory()->create();
        $legacyUser->assignRole($legacyAdmin);

        $this->seed(RoleAndPermissionSeeder::class);

        $this->assertNull(Role::where('name', 'Admin')->first());
        $this->assertTrue($legacyUser->fresh()->hasRole('admin'));

        $adminRole = Role::where('name', 'admin')->first();
        $this->assertTrue($adminRole->hasPermissionTo('admin.access'));
    }

    public function test_client_role_normalized_too(): void
    {
        Role::create(['name' => 'Client', 'guard_name' => 'web']);

        $this->seed(RoleAndPermissionSeeder::class);

        $this->assertNull(Role::where('name', 'Client')->first());
        $this->assertNotNull(Role::where('name', 'client')->first());
    }
}
