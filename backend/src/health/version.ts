import pkg from '../../package.json';

/** Version de l'API, lue à la compilation depuis package.json (source unique de vérité). */
export const APP_VERSION: string = pkg.version;
