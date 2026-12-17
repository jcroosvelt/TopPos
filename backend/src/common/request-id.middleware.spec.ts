import type { NextFunction, Request, Response } from 'express';
import { REQUEST_ID_HEADER, requestIdMiddleware } from './request-id.middleware';

function run(incoming?: string) {
  const req = {
    header: (name: string) => (name === REQUEST_ID_HEADER ? incoming : undefined),
  } as Request;
  const headers: Record<string, string> = {};
  const res = { setHeader: (k: string, v: string) => (headers[k] = v) } as unknown as Response;
  const next = jest.fn() as NextFunction;
  requestIdMiddleware(req, res, next);
  return { req, headers, next };
}

describe('requestIdMiddleware', () => {
  it('génère un identifiant quand le client n’en fournit pas', () => {
    const { req, headers, next } = run();
    expect(req.requestId).toMatch(/^[0-9a-f-]{36}$/);
    expect(headers[REQUEST_ID_HEADER]).toBe(req.requestId);
    expect(next).toHaveBeenCalledTimes(1);
  });

  it('réutilise un identifiant client sûr', () => {
    expect(run('client-req-12345').req.requestId).toBe('client-req-12345');
  });

  it.each(['short', 'has space in it 123', 'inj\r\nected: header', 'x'.repeat(65)])(
    'remplace un identifiant client dangereux ou invalide (%j)',
    (bad) => {
      expect(run(bad).req.requestId).not.toBe(bad);
    },
  );
});
