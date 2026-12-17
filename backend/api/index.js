// Point d'entrée de la fonction serverless Vercel.
// Charge le build `tsc` (dist/) : exactement le code testé en CI, sans recompilation par Vercel.
module.exports = require('../dist/src/serverless').default;
