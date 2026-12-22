import { SetMetadata } from '@nestjs/common';
import type { OptionalModule } from './modules';

export const REQUIRE_MODULE_KEY = 'toppos:requireModule';

/** La route n'existe que si le module est inclus dans le contrat de l'installation. */
export const RequireModule = (module: OptionalModule) => SetMetadata(REQUIRE_MODULE_KEY, module);
