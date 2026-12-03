declare global {
  namespace App {
    interface Locals {
      /** The signed-in admin's Google email (unset on the sign-in pages). */
      admin?: string;
    }
  }
}

export {};
