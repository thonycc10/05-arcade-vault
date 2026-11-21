import { createServerClient } from "@supabase/ssr";
import { cookies } from "next/headers";
import type { Database } from "./database.types";

// Cliente para Server Components y Server Actions.
// Lee cookies() => es dinámico: con cacheComponents usarlo dentro de <Suspense>
// o en Server Actions. Crear una instancia nueva por request (no reutilizar).
export async function createClient() {
  const cookieStore = await cookies();

  return createServerClient<Database>(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
    {
      cookies: {
        getAll() {
          return cookieStore.getAll();
        },
        setAll(cookiesToSet) {
          try {
            cookiesToSet.forEach(({ name, value, options }) =>
              cookieStore.set(name, value, options),
            );
          } catch {
            // Llamado desde un Server Component (cookies de solo lectura).
            // Es seguro ignorarlo: el proxy refresca la sesión en cada request.
          }
        },
      },
    },
  );
}
