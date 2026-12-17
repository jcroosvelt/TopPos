import { assertWithinOwnPermissions } from './access';
import { isPermissionCode, OWNER_ROLE_CODE, PERMISSIONS, SYSTEM_ROLES } from './catalog';

describe('catalogue de permissions', () => {
  it('ne contient ni doublon ni code mal formé', () => {
    expect(new Set(PERMISSIONS).size).toBe(PERMISSIONS.length);
    for (const p of PERMISSIONS) expect(p).toMatch(/^[a-z]+\.[a-z_]+$/);
  });

  it('les rôles système ne référencent que des permissions connues, sans doublon', () => {
    for (const role of SYSTEM_ROLES) {
      expect(new Set(role.permissions).size).toBe(role.permissions.length);
      for (const p of role.permissions) expect(isPermissionCode(p)).toBe(true);
    }
  });

  it('le propriétaire possède tout ; aucun autre rôle ne possède roles.manage', () => {
    const owner = SYSTEM_ROLES.find((r) => r.code === OWNER_ROLE_CODE);
    expect([...(owner?.permissions ?? [])].sort()).toEqual([...PERMISSIONS].sort());
    for (const r of SYSTEM_ROLES.filter((x) => x.code !== OWNER_ROLE_CODE)) {
      expect(r.permissions).not.toContain('roles.manage');
    }
  });

  it('le caissier ne peut ni gérer les utilisateurs ni modifier les prix', () => {
    const cashier = SYSTEM_ROLES.find((r) => r.code === 'cashier');
    expect(cashier?.permissions).not.toContain('users.manage');
    expect(cashier?.permissions).not.toContain('products.edit_price');
  });
});

describe('assertWithinOwnPermissions', () => {
  it('accepte un sous-ensemble et refuse une permission absente (403 privilege_escalation)', () => {
    const mine = new Set(['sales.view', 'users.manage']);
    expect(() => assertWithinOwnPermissions(['sales.view'], mine)).not.toThrow();
    expect(() => assertWithinOwnPermissions(['sales.view', 'roles.manage'], mine)).toThrow();
  });
});
