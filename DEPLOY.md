# Desplegar DevCtxEngine

Hay **dos cosas distintas** que puedes poner en la web, y van en plataformas
distintas porque son de naturaleza distinta:

| Qué | Dónde | Por qué |
|---|---|---|
| **El dashboard real** (`devctx web`: call-graph + memorias) | Fly.io / Render / Railway | Es un binario Rust + daemon DuckDB con un modelo de embeddings cargado. Necesita un host que corra contenedores de larga vida. |
| **La landing / documentación estática** | Vercel | Es HTML estático. Vercel es ideal para esto; **no** puede correr el daemon Rust. |

---

## 1. El dashboard en un host de contenedores

El repo trae `Dockerfile`, `deploy/entrypoint.sh`, `fly.toml` y `render.yaml`.
El build compila DuckDB desde fuente y descarga el ONNX Runtime (**~20–25 min, da
≥4 GB de RAM al builder**) y **hornea un índice de demo del propio repo**, así la
URL pública muestra datos reales sin depender de red en runtime. Usa el modelo
local por defecto (`minilm-l6`, ~90 MB) — **no necesita API key** para el demo.

### Probar en local primero

```bash
docker build -t devctxengine .
docker run -p 8080:8080 devctxengine
# abre http://localhost:8080
```

### Fly.io

```bash
fly launch --no-deploy      # crea/toma la app, conserva fly.toml
fly deploy                  # build en el remote builder de Fly
fly open                    # abre la URL pública
```

### Render

Conecta el repo en Render; detecta `render.yaml` (Blueprint). Usa al menos el
plan **standard** (los planes free/starter pueden quedarse sin memoria en el
build de DuckDB). El health check es `GET /health`.

### Railway

«New Project → Deploy from repo». Railway detecta el `Dockerfile` y asigna
`$PORT` automáticamente (el entrypoint ya hace bind a `0.0.0.0:$PORT`).

> **Nota de seguridad.** `devctx web` sirve el dashboard **sin autenticación**
> (es su diseño: pensado para uso local). En una URL pública cualquiera puede
> llegar a los endpoints de escritura (`/index`, …). Si quieres cerrarlo, cambia
> el entrypoint para usar `devctx api --addr 0.0.0.0:$PORT --token "$DEVCTX_API_TOKEN"`
> y define el secreto `DEVCTX_API_TOKEN`; `/`, `/assets/*` y `/health` quedan
> públicos, el resto exige `Authorization: Bearer <token>`.

---

## 2. Conectar las memorias a Supabase (equipo)

El dashboard puede quedarse con memorias locales (por contenedor) **o** enrutar
los niveles compartidos (`group`/`global`) a un **Supabase de equipo** con
autenticación por equipo (RLS + `team_members`). El `entrypoint.sh` lo activa
solo si le pasas las variables; escribe `${DEVCTX_HOME}/config.yaml` con
`shared.backend: supabase` y arranca el daemon central.

**Requisito duro:** el store compartido exige un **modelo de embeddings de API**
(OpenAI/Voyage) para que todos produzcan vectores idénticos (ver
[`docs/14-team-sharing-supabase.md`](docs/14-team-sharing-supabase.md) para el
esquema SQL, los equipos y la migración de memorias existentes).

Prepara Supabase una vez (resumen; detalle en el doc 14):

1. Crea el proyecto en <https://supabase.com> y corre
   `crates/devctx-supabase/migrations/0001_init.sql` en el SQL editor.
2. Crea tu equipo y añade miembros:
   ```sql
   insert into teams (name) values ('acme') returning id;        -- uuid del equipo
   insert into team_members (team_id, user_id) values ('<team-uuid>', '<auth-user-uuid>');
   ```

Luego define estos **secretos** en el host (no van en git ni en la imagen):

```bash
# Fly.io
fly secrets set \
  OPENAI_API_KEY=sk-... \
  DEVCTX_SUPABASE_URL=https://xxxx.supabase.co \
  DEVCTX_SUPABASE_KEY=<anon-o-service-role-key> \
  DEVCTX_SUPABASE_TEAM=<team-uuid>
```

En Render/Railway añádelos como variables de entorno del servicio
(`render.yaml` ya las declara con `sync:false`). Opcionales:
`DEVCTX_MEMORY_PROVIDER` (default `openai`) y `DEVCTX_MEMORY_MODEL`
(default `text-embedding-3-small`; la dimensión debe coincidir con el esquema SQL).

Con eso, cada `remember`/`recall` (CLI, MCP, TUI) de cualquier miembro lee y
escribe el mismo store, y la RLS impide ver memorias de otro equipo. Para volver
a local: quita las variables `DEVCTX_SUPABASE_*` y reinicia.

---

## 3. La landing / documentación estática en Vercel

El repo trae una landing autocontenida en `site/index.html` y un `vercel.json`
que publica la carpeta `site/` como sitio estático.

1. En Vercel: **Add New → Project** e importa `hector-manny/DevCtxEngine_`.
2. Framework preset: **Other**. No hace falta build command; `vercel.json` ya
   fija `outputDirectory: site`.
3. Deploy. Vercel te da una URL (`https://<proyecto>.vercel.app`).
4. Edita el botón «Ver el dashboard en vivo» en `site/index.html`
   (`id="dashboard-link"`) para apuntar a la URL del paso 1 (Fly/Render/Railway).

¿Prefieres publicar la **documentación** (`docs/`) en vez de la landing? Apunta
`outputDirectory` a un sitio generado (p. ej. mdBook: `mdbook build docs -d site`)
o cambia `site/` por tu salida estática — el resto del flujo de Vercel es igual.
