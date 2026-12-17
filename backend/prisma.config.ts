import { defineConfig } from 'prisma/config';

/**
 * Les migrations utilisent DIRECT_URL (connexion Neon directe, sans pooler).
 * À défaut, DATABASE_URL est utilisée (environnement local / CI).
 * Aucune valeur par défaut contenant des identifiants n'est fournie.
 */
export default defineConfig({
  schema: 'prisma/schema.prisma',
  migrations: { path: 'prisma/migrations' },
  datasource: {
    // `prisma generate` n'a pas besoin de connexion ; l'URL n'est exigée que pour migrer.
    url:
      process.env.DIRECT_URL ??
      process.env.DATABASE_URL ??
      'postgresql://invalid:invalid@localhost:5432/invalid',
  },
});
