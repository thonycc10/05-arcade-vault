import { createBrowserClient } from "@supabase/ssr";
import type { Database } from "./database.types";

// Cliente para Client Components. Usa solo la publishable key (la seguridad la da RLS).
export function createClient() {
  return createBrowserClient<Database>(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
  );
}
