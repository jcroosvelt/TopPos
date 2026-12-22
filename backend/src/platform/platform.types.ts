export interface PlatformAdminContext {
  id: string;
  email: string;
  fullName: string;
  mustChangePassword: boolean;
  requestId?: string;
}

declare module 'express-serve-static-core' {
  interface Request {
    platformAdmin?: PlatformAdminContext;
  }
}
