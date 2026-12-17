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
  THROTTLE_LIMIT: z.coerce.number().int().min(1).default(120),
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
