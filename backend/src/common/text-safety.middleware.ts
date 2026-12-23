import type { NextFunction, Request, Response } from 'express';

/** Octet nul ou demi-caractère Unicode isolé : PostgreSQL les refuse (erreur 500 sinon). */
// eslint-disable-next-line no-control-regex -- l'octet nul est précisément ce qu'on cherche
const UNSAFE = /\u0000|[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/;

function unsafe(value: unknown): boolean {
  if (typeof value === 'string') return UNSAFE.test(value);
  if (Array.isArray(value)) return value.some(unsafe);
  if (value && typeof value === 'object') {
    return Object.entries(value).some(([k, v]) => UNSAFE.test(k) || unsafe(v));
  }
  return false;
}

/** Refuse (400) une requête contenant du texte qu'aucun champ ne peut légitimement contenir. */
export function textSafetyMiddleware(req: Request, res: Response, next: NextFunction): void {
  if (!/%00/.test(req.originalUrl) && !unsafe(req.body)) return next();
  res.status(400).json({
    error: {
      code: 'invalid_characters',
      message: 'La requête contient des caractères non autorisés.',
      statusCode: 400,
      requestId: req.requestId,
    },
  });
}
