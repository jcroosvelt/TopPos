import { z } from 'zod';

const booleanString = z.enum(['true', 'false']).transform((value) => value === 'true');

const envSchema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  DATABASE_URL: z
    .string()
    .min(1, 'DATABASE_URL est obligatoire')
    .refine(
      (value) => /^postgres(ql)?:\/\//.test(value),
      'DATABASE_URL doit être une URL PostgreSQL',
    ),
  CORS_ORIGINS: z
    .string()
    .default('')
    .transform((value) =>
      value
        .split(',')
        .map((origin) => origin.trim())
        .filter((origin) => origin.length > 0),
    ),
  SWAGGER_ENABLED: booleanString.default(true),
  DB_POOL_MAX: z.coerce.number().int().min(1).max(20).default(3),
  THROTTLE_TTL_SECONDS: z.coerce.number().int().min(1).default(60),
  /**
   * Nombre de proxys de confiance devant l'API (0 = connexion directe). Vercel réécrit
   * `X-Forwarded-For` : 1 par défaut là-bas. Sans cela, tous les clients auraient l'adresse du proxy.
   */
  TRUST_PROXY_HOPS: z.coerce
    .number()
    .int()
    .min(0)
    .max(5)
    .default(() => (process.env.VERCEL ? 1 : 0)),
  THROTTLE_LIMIT: z.coerce.number().int().min(1).default(120),
  /** Secret de signature des jetons d'accès (HS256). Minimum 32 caractères, jamais versionné. */
  JWT_SECRET: z.string().min(32, 'JWT_SECRET doit contenir au moins 32 caractères'),
  /** Durée de vie du jeton de l'éditeur (pas de rafraîchissement : reconnexion). */
  PLATFORM_TOKEN_TTL_SECONDS: z.coerce.number().int().min(300).max(7200).default(1800),
  ACCESS_TOKEN_TTL_SECONDS: z.coerce.number().int().min(60).max(3600).default(900),
  REFRESH_TOKEN_TTL_DAYS: z.coerce.number().int().min(1).max(90).default(30),
  LOGIN_MAX_FAILURES: z.coerce.number().int().min(3).max(20).default(5),
  LOGIN_LOCK_MINUTES: z.coerce.number().int().min(1).max(1440).default(15),
  /** Coût scrypt (N = 2^valeur). 17 = recommandation OWASP ; abaissé uniquement dans les tests. */
  PASSWORD_SCRYPT_LOG_N: z.coerce.number().int().min(10).max(20).default(17),
  LOG_LEVEL: z.enum(['error', 'warn', 'log', 'debug', 'verbose']).default('log'),
});

export type AppEnv = z.infer<typeof envSchema>;

/**
 * Valide les variables d'environnement. Les messages d'erreur ne contiennent
 * jamais les valeurs fournies (elles peuvent être des secrets).
 */
export function parseEnv(source: NodeJS.ProcessEnv = process.env): AppEnv {
  const result = envSchema.safeParse(source);
  if (!result.success) {
    const details = result.error.issues
      .map((issue) => `${issue.path.join('.') || '(racine)'}: ${issue.message}`)
      .join('; ');
    throw new Error(`Configuration invalide : ${details}`);
  }
  const env = result.data;
  if (env.NODE_ENV === 'production' && env.CORS_ORIGINS.includes('*')) {
    throw new Error('Configuration invalide : CORS_ORIGINS ne doit pas contenir "*" en production');
  }
  return env;
}

export const APP_ENV = Symbol('APP_ENV');
