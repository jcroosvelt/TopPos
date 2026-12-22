/* eslint-disable no-console -- outil en ligne de commande : la sortie standard est son interface */
/**
 * Crée une entreprise cliente (réservé à l'éditeur).
 *   npm run provision:tenant -- --slug demo --name "Demo SARL" --currency USD \
 *     --owner-email patron@exemple.com --owner-name "Jean Patron"
 * Nécessite DATABASE_URL (rôle applicatif) et JWT_SECRET. Le mot de passe temporaire est
 * affiché une seule fois : le transmettre par un canal sûr ; il devra être changé à la 1re connexion.
 */
import { NestFactory } from '@nestjs/core';
import { AppModule } from '../src/app.module';
import { ProvisioningService } from '../src/provisioning/provisioning.service';

function arg(name: string): string | undefined {
  const i = process.argv.indexOf(`--${name}`);
  return i >= 0 ? process.argv[i + 1] : undefined;
}

async function main(): Promise<void> {
  const required = (n: string): string => {
    const v = arg(n);
    if (!v) throw new Error(`Argument manquant : --${n}`);
    return v;
  };
  const app = await NestFactory.createApplicationContext(AppModule.register(), {
    logger: ['error', 'warn'],
  });
  try {
    const result = await app.get(ProvisioningService).provisionTenant({
      slug: required('slug'),
      legalName: required('name'),
      baseCurrency: required('currency'),
      ownerEmail: required('owner-email'),
      ownerFullName: required('owner-name'),
      timezone: arg('timezone'),
      locale: arg('locale'),
      licenseDays: arg('license-days') ? Number(arg('license-days')) : undefined,
    });
    console.log(`Entreprise créée : ${result.slug} (${result.tenantId})`);
    console.log(`Propriétaire : ${required('owner-email')}`);
    console.log(`Mot de passe temporaire (affiché une seule fois) : ${result.temporaryPassword}`);
  } finally {
    await app.close();
  }
}

main().catch((error: unknown) => {
  console.error(error instanceof Error ? error.message : error);
  process.exit(1);
});
