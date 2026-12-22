/* eslint-disable no-console -- outil en ligne de commande : la sortie standard est son interface */
/**
 * Crée un compte de l'éditeur (Super Admin). Seul chemin de création : jamais d'API publique.
 *   npm run platform:create-admin -- --email editeur@exemple.com --name "Prénom Nom"
 * Nécessite DATABASE_URL (rôle applicatif) et JWT_SECRET. Le mot de passe temporaire est affiché
 * une seule fois ; il devra être changé à la première connexion.
 */
import { NestFactory } from '@nestjs/core';
import { AppModule } from '../src/app.module';
import { PlatformAuthService } from '../src/platform/platform-auth.service';

function arg(name: string): string | undefined {
  const i = process.argv.indexOf(`--${name}`);
  return i >= 0 ? process.argv[i + 1] : undefined;
}

async function main(): Promise<void> {
  const email = arg('email');
  const name = arg('name');
  if (!email || !name) throw new Error('Arguments requis : --email et --name');
  const app = await NestFactory.createApplicationContext(AppModule.register(), {
    logger: ['error', 'warn'],
  });
  try {
    const r = await app.get(PlatformAuthService).createAdmin(email, name);
    console.log(`Compte éditeur créé : ${email} (${r.id})`);
    console.log(`Mot de passe temporaire (affiché une seule fois) : ${r.temporaryPassword}`);
  } finally {
    await app.close();
  }
}

main().catch((error: unknown) => {
  console.error(error instanceof Error ? error.message : error);
  process.exit(1);
});
