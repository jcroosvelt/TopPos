export interface AuthContext {
  userId: string;
  tenantId: string;
  membershipId: string;
  sessionId: string;
  familyId: string;
  deviceId: string | null;
  roleId: string;
  roleCode: string;
  branchId: string | null;
  email: string;
  fullName: string;
  mustChangePassword: boolean;
  permissions: ReadonlySet<string>;
  requestId?: string;
}

/** Revendications du jeton d'accès. Les permissions n'y figurent volontairement pas : elles sont
 * relues en base à chaque requête pour que toute révocation soit immédiate. */
export interface AccessTokenClaims {
  sub: string; // userId
  tid: string; // tenantId
  mid: string; // membershipId
  sid: string; // refresh session id
}

declare module 'express-serve-static-core' {
  interface Request {
    auth?: AuthContext;
  }
}
