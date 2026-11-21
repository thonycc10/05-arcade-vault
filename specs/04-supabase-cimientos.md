# SPEC 04 — Cimientos de Supabase (clientes, esquema y RLS)

> **Status:** Approved
> **Depends on:** SPEC 01, SPEC 03
> **Date:** 2026-11-20
> **Objective:** Conectar la app Next.js al proyecto Supabase con clientes server/browser y refresco de sesión, crear en la base de datos las tablas `games`, `profiles`, `scores` y `contact_messages` con RLS, y guardar los mensajes de contacto en `contact_messages`, sin tocar el login mock ni los puntajes de la UI.

## Por qué existe esta spec

El proyecto Supabase (`public`) está vacío (0 tablas) y la app guarda todo en `localStorage` (`av_user`, `av_scores` en `components/user-provider.tsx`) o en mocks (`lib/data.ts`). Migrar auth, puntajes y ranking de una vez toca demasiadas áreas. Esta spec deja los cimientos (SDK, clientes, esquema, políticas, tipos) y un único flujo real: el formulario de contacto. Auth real y puntajes reales van en specs posteriores y se apoyan en lo que se deja aquí.

## Scope

**In:**

- Dependencias `@supabase/supabase-js` y `@supabase/ssr` en `package.json`.
- Variables de entorno `NEXT_PUBLIC_SUPABASE_URL` y `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`, documentadas en `.env.example` y definidas en `.env.local` (no versionado). Sin `service_role` en ningún archivo del repo.
- Clientes Supabase:
  - `lib/supabase/client.ts` — `createBrowserClient` para Client Components.
  - `lib/supabase/server.ts` — `createServerClient` con `cookies()` de `next/headers` para Server Components y Server Actions.
  - `lib/supabase/proxy.ts` + `proxy.ts` (raíz) — refresco de sesión por cookies en cada request (convención `proxy` de Next 16, sustituta de `middleware`).
- Tipos TypeScript generados con el MCP (`generate_typescript_types`) en `lib/supabase/database.types.ts`, usados por los dos clientes.
- Migraciones SQL versionadas en `supabase/migrations/`, aplicadas al proyecto con el MCP (`apply_migration`):
  - `0001_schema_rls.sql`: tablas `games`, `profiles`, `scores`, `contact_messages`, RLS activo en las 4, políticas, trigger `handle_new_user`, índices.
  - `0002_seed_games.sql`: INSERT de los 8 juegos de `GAMES` (`lib/data.ts`).
- Guardado en DB del formulario de contacto: `app/acerca/actions.ts` inserta en `contact_messages` además de enviar por Resend.
- Ruta de humo temporal que lee `games` con el cliente server, usada para verificar y **eliminada** en el último paso.
- Textos de UI sin cambios (español).

**Out of scope (para otras specs):**

- Supabase Auth real: registro, login, logout, OAuth. `UserProvider`, `auth-form.tsx` y `av_user` siguen en `localStorage`.
- Escribir o leer puntajes reales: `av_scores`, `seededScores`, Salón de la Fama, "actividad en vivo" y "top hoy" siguen con mocks.
- Que la UI lea el catálogo desde `games` (Biblioteca, detalle, Home siguen con `GAMES` de `lib/data.ts`).
- Panel o vista para leer `contact_messages` (no hay `SELECT` público por diseño).
- Rate limiting o CAPTCHA del contacto, ni cambios al envío con Resend.
- Realtime, Storage, Edge Functions, branching.
- Supabase CLI / stack local con Docker.
- Tests automatizados, i18n.

## Data model

Esquema `public`. Todas las tablas con RLS activo.

```sql
-- games: catálogo (espejo de GAMES en lib/data.ts, sin best/plays que se derivarán de scores)
create table public.games (
  id         text primary key,                      -- "bloque-buster"
  title      text not null,
  short      text not null,
  long       text not null,
  cat        text not null check (cat in ('ARCADE','PUZZLE','SHOOTER','VERSUS')),
  cover      text not null,                         -- clase CSS, p. ej. "cover-bricks"
  color      text not null check (color in ('cyan','magenta','green','yellow')),
  created_at timestamptz not null default now()
);

-- profiles: 1:1 con auth.users
create table public.profiles (
  id         uuid primary key references auth.users(id) on delete cascade,
  username   text not null unique check (char_length(username) between 3 and 20),
  created_at timestamptz not null default now()
);

-- scores: un registro por partida
create table public.scores (
  id         bigint generated always as identity primary key,
  user_id    uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  game_id    text not null references public.games(id),
  score      integer not null check (score >= 0),
  created_at timestamptz not null default now()
);
create index scores_game_score_idx on public.scores (game_id, score desc);

-- contact_messages: mensajes del formulario de /acerca
create table public.contact_messages (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (char_length(name)    between 1 and 80),
  email      text not null check (char_length(email)   between 3 and 254),
  message    text not null check (char_length(message) between 1 and 2000),
  created_at timestamptz not null default now()
);
```

Políticas RLS:

| Tabla              | SELECT  | INSERT                                                                         | UPDATE                          | DELETE |
| ------------------ | ------- | ------------------------------------------------------------------------------ | ------------------------------- | ------ |
| `games`            | público | —                                                                              | —                               | —      |
| `profiles`         | público | solo vía trigger (sin política)                                                | solo propio (`id = auth.uid()`) | —      |
| `scores`           | público | `user_id = (select auth.uid())` (autenticado)                                  | —                               | —      |
| `contact_messages` | ninguno | `anon` y `authenticated` (`with check (true)`; los límites van en los `CHECK`) | —                               | —      |

Trigger `handle_new_user` (`security definer`, `set search_path = ''`) en `auth.users` after insert: crea la fila en `profiles` con `username` tomado de `raw_user_meta_data->>'username'` o, si falta, `'player_' || left(id::text, 8)`.

Variables de entorno (`.env.local`, ver `.env.example`):

```
NEXT_PUBLIC_SUPABASE_URL=https://<project-ref>.supabase.co
NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY=sb_publishable_xxx
```

Convenciones:

- Nombres de tablas y columnas en inglés, `snake_case`; valores y textos de UI en español como hasta ahora.
- Tipos de `Database` importados desde `lib/supabase/database.types.ts`; no se escriben a mano.
- Migraciones numeradas `NNNN_nombre.sql`, inmutables una vez aplicadas (los cambios van en una migración nueva).

## Implementation plan

Antes de escribir código: leer `node_modules/next/dist/docs/01-app/03-api-reference/03-file-conventions/proxy.md` (convención `proxy`), `01-app/02-guides/authentication.md` y `authentication-with-cache-components.md`; revisar la doc vigente de Supabase vía MCP (`search_docs`: "Next.js server-side auth", `@supabase/ssr`, RLS). Con `cacheComponents: true`, cualquier lectura de `cookies()` es dinámica y debe ir dentro de `<Suspense>` o en una Server Action.

1. **Dependencias y entorno.** `npm install @supabase/supabase-js @supabase/ssr`. Obtener URL y publishable key con los MCP `get_project_url` y `get_publishable_keys`; agregarlas a `.env.local` y documentarlas (sin valores reales) en `.env.example`. Verificar: `npm run lint` pasa; `git status` no muestra `.env.local`.
2. **Migración de esquema.** Crear `supabase/migrations/0001_schema_rls.sql` (tablas, índices, RLS, políticas, trigger) y aplicarla con `apply_migration`. Verificar: `list_tables` (schema `public`, verbose) muestra las 4 tablas con RLS activo; `get_advisors` (security) no reporta tablas sin RLS ni funciones sin `search_path`.
3. **Seed de juegos.** Crear `supabase/migrations/0002_seed_games.sql` con los 8 `GAMES` (mismos `id`, `title`, `short`, `long`, `cat`, `cover`, `color`) y aplicarla. Verificar: `execute_sql` con `select count(*) from public.games` devuelve 8 y los `id` coinciden con `lib/data.ts`.
4. **Tipos y clientes.** Generar tipos con `generate_typescript_types` → `lib/supabase/database.types.ts`. Crear `lib/supabase/client.ts` y `lib/supabase/server.ts` tipados con `Database`. Verificar: `npm run lint` y `npx tsc --noEmit` sin errores.
5. **Proxy de sesión.** Crear `lib/supabase/proxy.ts` (`updateSession(request)`) y `proxy.ts` en la raíz que lo invoca, con `matcher` que excluya `_next/static`, `_next/image`, `favicon.ico` y assets. No bloquea ni redirige rutas. Verificar: `npm run dev` arranca y `/`, `/biblioteca`, `/acerca`, `/auth`, `/salon` cargan igual que antes.
6. **Guardar contacto.** En `app/acerca/actions.ts`, tras `resend.emails.send` exitoso, insertar `{ name, email, message }` en `contact_messages` con el cliente server (sin `.select()`, no hay política de lectura). Si el insert falla: `console.error` en servidor y la acción igual devuelve `{ ok: true }` (el correo ya salió). Honeypot lleno: no inserta. Verificar: enviar un mensaje válido en `/acerca` y confirmar con `execute_sql` que aparece la fila.
7. **Verificación y limpieza.** Crear ruta temporal `app/supabase-smoke/page.tsx` (Server Component dentro de `<Suspense>`) que lista `games` con el cliente server; comprobar 8 filas en el navegador y que un `select` sobre `contact_messages` con la publishable key devuelve 0 filas. Eliminar la ruta de humo. Verificar: `npm run build` y `npm run lint` sin errores; `get_advisors` (security y performance) revisado; `grep -rn "service_role" .` sin resultados.

## Acceptance criteria

- [ ] `npm run build` y `npm run lint` terminan sin errores.
- [ ] `@supabase/supabase-js` y `@supabase/ssr` figuran en `package.json`; `.env.example` incluye `NEXT_PUBLIC_SUPABASE_URL` y `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`; `.env.local` no está en git.
- [ ] `list_tables` en `public` devuelve exactamente `games`, `profiles`, `scores` y `contact_messages`, las 4 con RLS activo.
- [ ] `select count(*) from public.games` devuelve 8 y los `id` son los mismos que `GAMES` en `lib/data.ts`.
- [ ] Existen `supabase/migrations/0001_schema_rls.sql` y `0002_seed_games.sql` y su contenido coincide con lo aplicado (`list_migrations` muestra ambas).
- [ ] `get_advisors` (security) no reporta tablas sin RLS ni funciones con `search_path` mutable en las tablas de esta spec.
- [ ] Con la publishable key (rol `anon`): `select` sobre `games` devuelve 8 filas; `select` sobre `contact_messages` devuelve 0 filas; `insert` en `scores` es rechazado.
- [ ] Un `insert` en `contact_messages` con `message` de más de 2000 caracteres es rechazado por el `CHECK`.
- [ ] Existen `lib/supabase/client.ts`, `lib/supabase/server.ts`, `lib/supabase/proxy.ts`, `proxy.ts` y `lib/supabase/database.types.ts`; los dos clientes usan el tipo `Database`.
- [ ] Enviar el formulario de `/acerca` con datos válidos sigue mostrando el terminal de éxito, llega el correo y aparece una fila en `contact_messages` con el nombre, correo y mensaje enviados.
- [ ] Con el honeypot lleno no se envía correo ni se crea fila en `contact_messages`.
- [ ] Si el insert en `contact_messages` falla, el usuario igual ve el terminal de éxito y el error queda solo en `console.error` del servidor.
- [ ] `/`, `/biblioteca`, `/auth`, `/salon`, `/acerca` y `/juegos/*` cargan sin errores de consola ni de hidratación; el login mock y `av_scores` en `localStorage` siguen funcionando.
- [ ] `NEXT_PUBLIC_SUPABASE_*` son las únicas variables Supabase del repo; `grep -rn "service_role" .` (excluyendo `node_modules`) no devuelve resultados.
- [ ] La ruta `app/supabase-smoke` no existe al terminar.

## Decisions

- **Sí:** dividir en cimientos ahora, auth y puntajes reales después. Esta spec ya toca 4 áreas (SDK, esquema, proxy, contacto); sumar auth y ranking volvería la spec inmanejable.
- **Sí:** `@supabase/ssr` con clientes separados browser/server y proxy de refresco de sesión. Es el patrón vigente para App Router; deja lista la cookie de sesión para la spec de Auth.
- **No:** `@supabase/auth-helpers-nextjs`. Deprecado a favor de `@supabase/ssr`.
- **Sí:** `proxy.ts` (no `middleware.ts`). Convención de Next 16; el proxy solo refresca sesión, no protege rutas.
- **Sí:** solo publishable key. Con RLS correcto no hace falta `service_role`; así no existe riesgo de filtrarla.
- **Sí:** migraciones SQL en `supabase/migrations/` aplicadas con el MCP. Historial en git sin necesitar Docker ni CLI local.
- **No:** Supabase CLI / stack local. Más setup del que justifica un MVP; se revisa si se requieren entornos de prueba.
- **Sí:** 4 tablas (`games`, `profiles`, `scores`, `contact_messages`) en una sola migración de esquema. Las FK entre ellas (`scores` → `profiles`/`games`) deben crearse juntas.
- **Sí:** `scores.user_id` referencia `profiles(id)` y no `auth.users`. Permite unir con `username` para el Salón de la Fama sin tocar el esquema `auth`.
- **Sí:** `games` sin columnas `best` y `plays`. Son datos derivables de `scores`; guardarlos duplicaría la fuente de verdad. La UI sigue usando `GAMES` hasta la spec que la migre.
- **Sí:** sembrar los 8 juegos. Sin ellos `scores.game_id` no podría insertarse y la FK quedaría sin uso.
- **Sí:** RLS "público lee, dueño escribe". `games`, `profiles` y `scores` son legibles por todos (ranking público); escribir exige ser el dueño. `contact_messages` permite insertar a anónimos y no se puede leer con claves públicas.
- **Sí:** trigger `handle_new_user` con `security definer` y `search_path = ''`. Crea el perfil automáticamente al registrarse; no hay política de INSERT en `profiles` que un cliente pueda abusar.
- **Sí:** insertar en `contact_messages` después de Resend, y que un fallo del insert no afecte la respuesta. El correo es el canal principal (SPEC 03); la DB es respaldo, y no se debe mostrar error si el mensaje ya llegó.
- **No:** guardar en DB antes de enviar el correo. Si el correo fallara, el usuario vería error aunque el mensaje ya esté guardado, y un reintento lo duplicaría.
- **Sí:** ruta de humo temporal eliminada al final. Verifica la lectura real con el cliente server sin dejar código de prueba.
- **Sí:** el login mock y los puntajes de `localStorage` no se tocan. Mezclar ambos mundos en una spec de cimientos aumenta el riesgo de romper SPEC 01.

## Risks

| Riesgo                                                                          | Mitigación                                                                                                                                   |
| ------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------- |
| Las migraciones se aplican al único proyecto Supabase (sin entorno de pruebas)  | Esquema vacío previo (0 tablas); migraciones pequeñas e inmutables; revisar con `list_tables` y `get_advisors` tras cada una.                |
| `cookies()` en el cliente server rompe el prerender con `cacheComponents: true` | Usarlo solo en Server Actions y dentro de `<Suspense>`; leer la guía `authentication-with-cache-components.md` antes del paso 4.             |
| Políticas RLS demasiado abiertas (insert anónimo en `contact_messages`)         | Límites de longitud en `CHECK`; sin `SELECT`; honeypot de SPEC 03 evita el insert de bots simples. Rate limiting queda para una spec futura. |
| Spam de filas en `contact_messages` con la publishable key                      | Aceptado para MVP; el `CHECK` acota el tamaño; se evalúa limpieza o rate limit si aparece abuso.                                             |
| La función del trigger con `security definer` abre escalada de privilegios      | `set search_path = ''`, nombres calificados (`public.profiles`), verificado con `get_advisors`.                                              |
| Colisión de `username` en el trigger (restricción `unique`)                     | Fallback `player_<8 chars del uuid>`; la spec de Auth definirá el flujo de elección de username.                                             |
| El proxy añade latencia a todas las rutas                                       | `matcher` excluye assets estáticos; el refresco solo toca cookies.                                                                           |
| Seed de `games` desincronizado de `lib/data.ts`                                 | Criterio de aceptación comprueba los 8 `id`; la spec que migre la UI eliminará `GAMES`.                                                      |
| Publishable key expuesta en el bundle                                           | Es su uso previsto; la seguridad depende de RLS, verificada en los criterios con el rol `anon`.                                              |

## What is **not** in this spec

- Supabase Auth real (registro, login, logout, OAuth) ni cambios a `UserProvider` / `auth-form.tsx`.
- Puntajes reales: guardar partidas, Salón de la Fama, actividad en vivo y top del día con datos de la DB.
- Que Biblioteca, detalle o Home lean `games` desde Supabase.
- Panel para leer o administrar `contact_messages`.
- Rate limiting, CAPTCHA, Realtime, Storage, Edge Functions o branching.
- Supabase CLI / entorno local con Docker.
- Tests automatizados e i18n.
