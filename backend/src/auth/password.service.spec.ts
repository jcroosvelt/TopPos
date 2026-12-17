import { parseEnv } from '../config/env';
import { PasswordService } from './password.service';

const service = new PasswordService(
  parseEnv({
    DATABASE_URL: 'postgresql://u:p@localhost:5432/d',
    JWT_SECRET: 'unit-test-secret-with-more-than-32-characters',
    PASSWORD_SCRYPT_LOG_N: '11',
  }),
);

describe('PasswordService', () => {
  it('hache avec sel aléatoire et vérifie', async () => {
    const h1 = await service.hash('Mot-de-passe-solide-1');
    const h2 = await service.hash('Mot-de-passe-solide-1');
    expect(h1).not.toBe(h2);
    expect(h1.startsWith('scrypt$')).toBe(true);
    expect(h1).not.toContain('Mot-de-passe');
    expect(await service.verify('Mot-de-passe-solide-1', h1)).toBe(true);
    expect(await service.verify('Mot-de-passe-solide-2', h1)).toBe(false);
  });

  it('refuse proprement un hachage corrompu ou inconnu', async () => {
    expect(await service.verify('x', 'pas-un-hash')).toBe(false);
    expect(await service.verify('x', 'scrypt$abc$8$1$AAAA$BBBB')).toBe(false);
    expect(await service.verify('x', 'bcrypt$10$a$b$c$d')).toBe(false);
  });

  it('signale un coût inférieur au coût configuré (rehachage)', async () => {
    const weak = new PasswordService(
      parseEnv({
        DATABASE_URL: 'postgresql://u:p@localhost:5432/d',
        JWT_SECRET: 'unit-test-secret-with-more-than-32-characters',
        PASSWORD_SCRYPT_LOG_N: '10',
      }),
    );
    const old = await weak.hash('Mot-de-passe-solide-1');
    expect(service.needsRehash(old)).toBe(true);
    expect(service.needsRehash(await service.hash('Mot-de-passe-solide-1'))).toBe(false);
  });

  it('génère des mots de passe temporaires de 16 caractères, conformes à la politique', () => {
    const seen = new Set<string>();
    for (let i = 0; i < 50; i++) {
      const p = service.generateTemporary();
      expect(p).toHaveLength(16);
      expect(service.validatePolicy(p)).toBeNull();
      seen.add(p);
    }
    expect(seen.size).toBe(50);
  });

  it('applique la politique : longueur 10–128, pas l’e-mail', () => {
    expect(service.validatePolicy('court')).not.toBeNull();
    expect(service.validatePolicy('a'.repeat(129))).not.toBeNull();
    expect(service.validatePolicy('Un-bon-mot-de-passe')).toBeNull();
    expect(
      service.validatePolicy('jean@exemple.com', { email: 'jean@exemple.com' }),
    ).not.toBeNull();
  });
});
