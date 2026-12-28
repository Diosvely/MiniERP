# Instalación propia

Para probar MiniERP no hace falta instalar nada: está la [demo](https://minierp-6ty.pages.dev/?demo). Esto es para montar tu propia copia. Volver al [README](../README.md).

1. **Base de datos.** En un proyecto de Supabase:
   - activa **`pg_cron`** en *Database → Extensions* (para la limpieza de invitados y de las empresas temporales);
   - en el *SQL Editor*, ejecuta en orden todas las de `database/migrations/` (de la 0001 a la última).
   - comprueba que no falta nada: pega `database/diagnostico-supabase.sql` (solo lee) en el *SQL Editor*. Si no
     devuelve ninguna fila, tu base de datos coincide con el repositorio.
2. **API.** En *Project Settings → Data API → Exposed schemas*, añade `erp`.
3. **Invitados** (opcional, **después** de la migración 0015): *Authentication → Sign In / Providers* → activa
   **Allow anonymous sign-ins**.
4. **Propietario.** Nombra tu usuario como *owner* (solo desde el SQL Editor: nadie puede hacerse owner desde la
   web):
   ```sql
   insert into erp.app_profiles (user_id, app_role, max_companies)
   select id, 'owner', null from auth.users where email = 'tu-correo@ejemplo.com';
   ```
   Para dar acceso a otra persona a una empresa: que se registre (o créala en *Authentication › Users › Add
   user*) y después, en la empresa, abre **Accesos** (modo Auditor).
5. **Web.** En `frontend/`, copia `.env.example` como `.env.local` (nunca se sube a Git; usa solo la clave
   **publicable**):
   ```
   VITE_SUPABASE_URL=https://TU-PROYECTO.supabase.co
   VITE_SUPABASE_KEY=sb_publishable_...
   VITE_TURNSTILE_SITE_KEY=           # opcional: CAPTCHA (paso 8)
   ```
   Si el CAPTCHA ya está activado en Supabase, en local **hace falta** la `VITE_TURNSTILE_SITE_KEY` (la misma Site Key)
   y que el widget de Turnstile acepte `localhost`; si no, no se puede entrar. Entra por `http://localhost:5173`.
   Después:
   ```bash
   npm install
   npm run dev
   ```
6. **Despliegue.** En Cloudflare Pages:
   - *Root directory*: `frontend`
   - *Build command*: `npm run build`
   - *Output directory*: `dist`
   - Variables `VITE_SUPABASE_URL` y `VITE_SUPABASE_KEY`.
7. **IA** (opcional). En Cloudflare Pages:
   - en *Settings → Bindings*, añade un binding de **Workers AI** llamado `AI`, tanto en **Production** como en
     **Preview**;
   - las funciones de `/api` usan las mismas variables `VITE_SUPABASE_URL` y `VITE_SUPABASE_KEY` del paso 6, y
     `AI_MODEL` / `TUTOR_MODEL` / `CHAT_MODEL` son opcionales, para probar otro modelo (el del chat tiene que saber usar
     herramientas);
   - vuelve a desplegar, porque los bindings solo se aplican a los despliegues nuevos;
   - el plan gratuito incluye 10.000 *neuronas* al día.
8. **CAPTCHA** (opcional, recomendado si la web es pública). **En este orden**:
   - Cloudflare → **Turnstile** → crea un widget para tu dominio de Pages (y `localhost`);
   - en Pages, añade `VITE_TURNSTILE_SITE_KEY` (Production y Preview) y despliega;
   - comprueba que aparece el recuadro y, **después**, en Supabase → *Authentication → Attack Protection* activa el
     CAPTCHA con Turnstile y su *Secret Key*. Si lo activas antes, nadie podrá entrar.

### Pruebas de la base de datos (PostgreSQL local)

Con PostgreSQL instalado (Linux, WSL o Git Bash):

```bash
bash scripts/test-db.sh            # las 95 pruebas, cada una en una base limpia
bash scripts/test-db.sh fase25     # solo las que contienen "fase25"
```

### Tests de la web

```bash
cd frontend
npm test                           # los tests de la web con Vitest
```

### Importar una contabilidad propia

Para traer el diario de otro programa, prepáralo con la **plantilla del laboratorio**: una fila por apunte con
`fecha;asiento;tipo;cuenta;nombre;debe;haber;concepto;documento`, subcuentas de la misma longitud y asientos
cuadrados. El ERP también lee directamente los diarios en Excel y los de Business Central (CSV).
