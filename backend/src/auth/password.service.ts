import { Inject, Injectable } from '@nestjs/common';
import { randomBytes, randomInt, scrypt, timingSafeEqual, ScryptOptions } from 'node:crypto';
import { APP_ENV, AppEnv } from '../config/env';

const KEY_LENGTH = 64;
const BLOCK_SIZE = 8;
const PARALLELISM = 1;
const FORMAT = 'scrypt';
// Alphabet sans caractères ambigus (0/O, 1/l/I) pour les mots de passe temporaires dictés à l'oral.
const TEMP_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789';

export const PASSWORD_MIN_LENGTH = 10;
export const PASSWORD_MAX_LENGTH = 128;

function derive(
  password: string,
  salt: Buffer,
  options: ScryptOptions & { keylen: number },
): Promise<Buffer> {
  const { keylen, ...scryptOptions } = options;
  return new Promise((resolve, reject) => {
    scrypt(password, salt, keylen, scryptOptions, (error, key) =>
      error ? reject(error) : resolve(key),
    );
  });
}

/**
 * Hachage de mots de passe par scrypt (module natif Node : aucune dépendance native à déployer
 * sur Vercel). Format : `scrypt$N$r$p$salt$hash` — les paramètres sont stockés avec le hash, ce qui
 * permet de renforcer le coût plus tard (`needsRehash`) sans invalider les comptes existants.
 */
@Injectable()
export class PasswordService {
  private dummyHash?: Promise<string>;

  constructor(@Inject(APP_ENV) private readonly env: AppEnv) {}

  private get cost(): number {
    return 2 ** this.env.PASSWORD_SCRYPT_LOG_N;
  }

  private normalize(password: string): string {
    return password.normalize('NFKC');
  }

  private options(n: number): ScryptOptions & { keylen: number } {
    return {
      keylen: KEY_LENGTH,
      N: n,
      r: BLOCK_SIZE,
      p: PARALLELISM,
      maxmem: 256 * 1024 * 1024,
    };
  }

  async hash(password: string): Promise<string> {
    const salt = randomBytes(16);
    const key = await derive(this.normalize(password), salt, this.options(this.cost));
    return [
      FORMAT,
      this.cost,
      BLOCK_SIZE,
      PARALLELISM,
      salt.toString('base64'),
      key.toString('base64'),
    ].join('$');
  }

  async verify(password: string, stored: string): Promise<boolean> {
    const parts = stored.split('$');
    if (parts.length !== 6 || parts[0] !== FORMAT) return false;
    const n = Number(parts[1]);
    const r = Number(parts[2]);
    const p = Number(parts[3]);
    // Refuse les paramètres aberrants (hash corrompu) avant de réserver de la mémoire.
    if (
      !Number.isInteger(n) ||
      n < 2 ** 10 ||
      n > 2 ** 20 ||
      r !== BLOCK_SIZE ||
      p !== PARALLELISM
    ) {
      return false;
    }
    const salt = Buffer.from(parts[4], 'base64');
    const expected = Buffer.from(parts[5], 'base64');
    if (expected.length !== KEY_LENGTH) return false;
    const actual = await derive(this.normalize(password), salt, this.options(n));
    return timingSafeEqual(actual, expected);
  }

  needsRehash(stored: string): boolean {
    const parts = stored.split('$');
    return parts.length !== 6 || parts[0] !== FORMAT || Number(parts[1]) < this.cost;
  }

  /**
   * Dépense le même temps de calcul qu'une vérification réelle. À appeler quand le compte
   * n'existe pas, pour ne pas révéler son existence par le temps de réponse.
   */
  async burn(password: string): Promise<void> {
    this.dummyHash ??= this.hash('dummy-password-for-timing-equalization');
    await this.verify(password, await this.dummyHash);
  }

  /** Mot de passe temporaire aléatoire (16 caractères, ~93 bits d'entropie). */
  generateTemporary(): string {
    let value = '';
    for (let i = 0; i < 16; i += 1) value += TEMP_ALPHABET[randomInt(TEMP_ALPHABET.length)];
    return value;
  }

  /** Politique minimale : longueur, pas uniquement des espaces, différent de l'identifiant. */
  validatePolicy(password: string, context: { email?: string } = {}): string | null {
    if (password.length < PASSWORD_MIN_LENGTH) {
      return `Le mot de passe doit contenir au moins ${PASSWORD_MIN_LENGTH} caractères.`;
    }
    if (password.length > PASSWORD_MAX_LENGTH) {
      return `Le mot de passe ne doit pas dépasser ${PASSWORD_MAX_LENGTH} caractères.`;
    }
    if (password.trim().length === 0) return 'Le mot de passe ne peut pas être vide.';
    if (context.email && password.toLowerCase() === context.email.toLowerCase()) {
      return "Le mot de passe ne peut pas être identique à l'e-mail.";
    }
    return null;
  }
}
