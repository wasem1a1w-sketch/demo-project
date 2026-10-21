<?php

namespace Database\Seeders;

use Illuminate\Database\Seeder;
use Spatie\Permission\Models\Permission;
use Spatie\Permission\Models\Role;
use Spatie\Permission\PermissionRegistrar;

class RoleAndPermissionSeeder extends Seeder
{
    public function run(): void
    {
        app(PermissionRegistrar::class)->forgetCachedPermissions();

        $permissions = [
            'admin.access',
            'dashboard.view',
            'products.create',
            'products.read',
            'products.update',
            'products.delete',
            'products.images.delete',
            'reviews.read',
            'reviews.update',
            'reviews.delete',
            'orders.read',
            'orders.update',
            'categories.create',
            'categories.read',
            'categories.update',
            'categories.delete',
            'users.create',
            'users.read',
            'users.update',
            'users.delete',
            'roles.create',
            'roles.read',
            'roles.update',
            'roles.delete',
            'settings.read',
            'settings.update',
            'coupons.read',
            'coupons.create',
            'coupons.update',
            'coupons.delete',
            'activity-logs.read',
            'exceptions.read',
        ];

        foreach ($permissions as $permission) {
            Permission::firstOrCreate(
                ['name' => $permission, 'guard_name' => 'web']
            );
        }

        // The codebase uses lowercase system roles everywhere ('admin', 'client':
        // AuthController, UserController filters, RoleController protection, tests).
        // Rename legacy 'Admin'/'Client' rows (and migrate their members) so
        // existing databases converge to the canonical casing on re-seed.
        $this->normalizeSystemRole('Admin', 'admin');
        $this->normalizeSystemRole('Client', 'client');

        $admin = Role::firstOrCreate(['name' => 'admin', 'guard_name' => 'web']);
        $admin->syncPermissions(Permission::pluck('id')->toArray());

        Role::firstOrCreate(['name' => 'client', 'guard_name' => 'web']);
    }

    /**
     * Merge a legacy-cased system role into its canonical lowercase name.
     *
     * - Only legacy row exists  → rename it in place.
     * - Both rows exist          → move members over, detach pivots, delete legacy.
     * - Only canonical exists    → nothing to do.
     */
    private function normalizeSystemRole(string $legacy, string $canonical, string $guard = 'web'): void
    {
        $legacyRole = Role::where('name', $legacy)->where('guard_name', $guard)->first();
        $canonicalRole = Role::where('name', $canonical)->where('guard_name', $guard)->first();

        if (! $legacyRole) {
            return;
        }

        if (! $canonicalRole) {
            $legacyRole->update(['name' => $canonical]);

            return;
        }

        foreach ($legacyRole->users as $user) {
            $user->assignRole($canonical);
        }

        $legacyRole->users()->detach();
        $legacyRole->delete();
    }
}
