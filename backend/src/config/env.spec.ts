import { parseEnv } from './env';

const valid = {
  DATABASE_URL: 'postgresql://u:p@localhost:5432/db',
  JWT_SECRET: 'x'.repeat(32),
};

describe('parseEnv', () => {
  it('applique les valeurs par défaut sûres', () => {
    const env = parseEnv(valid);
    expect(env.NODE_ENV).toBe('development');
    expect(env.CORS_ORIGINS).toEqual([]);
    expect(env.DB_POOL_MAX).toBe(3);
    expect(env.SWAGGER_ENABLED).toBe(true);
  });

  it('refuse une configuration sans DATABASE_URL', () => {
    expect(() => parseEnv({})).toThrow(/DATABASE_URL/);
  });

  it("refuse une URL qui n'est pas PostgreSQL", () => {
    expect(() => parseEnv({ DATABASE_URL: 'mysql://u:p@h/db' })).toThrow(/PostgreSQL/);
  });

  it('découpe CORS_ORIGINS et ignore les entrées vides', () => {
    const env = parseEnv({ ...valid, CORS_ORIGINS: ' https://a.test , ,https://b.test' });
    expect(env.CORS_ORIGINS).toEqual(['https://a.test', 'https://b.test']);
  });

  it('interdit le joker CORS en production', () => {
    expect(() => parseEnv({ ...valid, NODE_ENV: 'production', CORS_ORIGINS: '*' })).toThrow(/CORS/);
  });

  it('ne divulgue jamais la valeur du secret dans le message d’erreur', () => {
    const secret = 'mysql://admin:SuperSecret123@host/db';
    try {
      parseEnv({ DATABASE_URL: secret });
      throw new Error('aurait dû échouer');
    } catch (error) {
      expect(String((error as Error).message)).not.toContain('SuperSecret123');
    }
  });

  it('borne la taille du pool', () => {
    expect(() => parseEnv({ ...valid, DB_POOL_MAX: '500' })).toThrow(/DB_POOL_MAX/);
  });
});
