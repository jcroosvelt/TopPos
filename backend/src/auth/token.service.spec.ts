import jwt from 'jsonwebtoken';
import { randomUUID } from 'node:crypto';
import { parseEnv } from '../config/env';
import { TokenService } from './token.service';

const SECRET = 'unit-test-secret-with-more-than-32-characters';
const env = (extra: Record<string, string> = {}) =>
  parseEnv({
    DATABASE_URL: 'postgresql://u:p@localhost:5432/d',
    JWT_SECRET: SECRET,
    ...extra,
  });
const claims = () => ({
  sub: randomUUID(),
  tid: randomUUID(),
  mid: randomUUID(),
  sid: randomUUID(),
});

describe('TokenService', () => {
  const service = new TokenService(env());

  it('signe puis vérifie un jeton valide', () => {
    const c = claims();
    expect(service.verifyAccess(service.signAccess(c))).toEqual(c);
  });

  it('refuse un jeton signé avec un autre secret', () => {
    const forged = jwt.sign(claims(), 'un-autre-secret-de-plus-de-32-caracteres!!', {
      algorithm: 'HS256',
      issuer: 'toppos-api',
      audience: 'toppos-clients',
    });
    expect(() => service.verifyAccess(forged)).toThrow();
  });

  it('refuse alg=none', () => {
    const header = Buffer.from('{"alg":"none","typ":"JWT"}').toString('base64url');
    const body = Buffer.from(
      JSON.stringify({ ...claims(), iss: 'toppos-api', aud: 'toppos-clients' }),
    ).toString('base64url');
    expect(() => service.verifyAccess(`${header}.${body}.`)).toThrow();
  });

  it('refuse un jeton expiré, un mauvais émetteur et une mauvaise audience', () => {
    const base = { algorithm: 'HS256' as const };
    const expired = jwt.sign(claims(), SECRET, {
      ...base,
      issuer: 'toppos-api',
      audience: 'toppos-clients',
      expiresIn: -10,
    });
    const badIssuer = jwt.sign(claims(), SECRET, {
      ...base,
      issuer: 'autre',
      audience: 'toppos-clients',
    });
    const badAudience = jwt.sign(claims(), SECRET, {
      ...base,
      issuer: 'toppos-api',
      audience: 'autre',
    });
    for (const token of [expired, badIssuer, badAudience]) {
      expect(() => service.verifyAccess(token)).toThrow();
    }
  });

  it('refuse un jeton dont une revendication n’est pas un UUID', () => {
    const token = jwt.sign({ ...claims(), tid: "1' OR '1'='1" }, SECRET, {
      algorithm: 'HS256',
      issuer: 'toppos-api',
      audience: 'toppos-clients',
    });
    expect(() => service.verifyAccess(token)).toThrow();
  });

  it('ne place aucune permission dans le jeton', () => {
    const payload = jwt.decode(service.signAccess(claims())) as Record<string, unknown>;
    expect(Object.keys(payload).sort()).toEqual([
      'aud',
      'exp',
      'iat',
      'iss',
      'mid',
      'sid',
      'sub',
      'tid',
    ]);
  });

  it('jeton de rafraîchissement : forme, unicité, hachage déterministe et analyse', () => {
    const tenantId = randomUUID();
    const a = service.generateRefresh(tenantId);
    const b = service.generateRefresh(tenantId);
    expect(a.token).not.toBe(b.token);
    expect(a.hash).toBe(service.hashRefresh(a.token));
    expect(a.hash).not.toContain(a.token);
    expect(service.parseRefresh(a.token)).toEqual({ tenantId });
    expect(service.parseRefresh('nimportequoi')).toBeNull();
    expect(service.parseRefresh(`pas-un-uuid.${'a'.repeat(43)}`)).toBeNull();
  });
});
