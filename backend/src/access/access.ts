import { ForbiddenException } from '@nestjs/common';

/**
 * Règle anti-escalade de privilèges : on ne peut attribuer, modifier ou gérer que ce que l'on
 * possède soi-même. Un administrateur sans `roles.manage` ne peut donc ni se promouvoir
 * propriétaire, ni attribuer ce rôle, ni modifier un propriétaire.
 */
export function assertWithinOwnPermissions(
  required: Iterable<string>,
  held: ReadonlySet<string>,
): void {
  for (const code of required) {
    if (!held.has(code)) {
      throw new ForbiddenException({
        code: 'privilege_escalation',
        message: 'Vous ne pouvez pas accorder ou gérer des droits que vous ne possédez pas.',
      });
    }
  }
}
