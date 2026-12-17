/**
 * Limite de débit des routes d'authentification. Le script de test d'intégration peut la lever
 * (jamais hors `NODE_ENV=test`) afin d'enchaîner des centaines de connexions.
 */
export const authLimit = (base: number) => (): number =>
  process.env.NODE_ENV === 'test' && process.env.TOPPOS_TEST_NO_AUTH_THROTTLE === '1'
    ? Number.MAX_SAFE_INTEGER
    : base;
