<script lang="ts">
  import Seo from '$lib/components/Seo.svelte';

  const compose = `services:
  suwayomi:
    image: ghcr.io/suwayomi/suwayomi-server:stable
    restart: unless-stopped
    ports:
      - "4567:4567"
    environment:
      - TZ=Etc/UTC
      - AUTH_MODE=basic_auth
      - AUTH_USERNAME=choose-a-name
      - AUTH_PASSWORD=choose-a-long-password
    volumes:
      - ./suwayomi:/home/suwayomi/.local/share/Tachidesk`;

  const flaresolverr = `  # optional, in the same file: helps with sites behind Cloudflare checks
  flaresolverr:
    image: ghcr.io/flaresolverr/flaresolverr:latest
    restart: unless-stopped

# and add to the suwayomi service's environment:
#     - FLARESOLVERR_ENABLED=true
#     - FLARESOLVERR_URL=http://flaresolverr:8191`;
</script>

<Seo
  title="Suwayomi setup guide"
  path="/guides/suwayomi"
  description="Run Android manga extensions for Yorin on iPhone, desktop and Android through your own Suwayomi server: hosting options, Docker setup, keeping it private and connecting it."
/>

<div class="container page">
  <header class="head">
    <p class="eyebrow">Guide</p>
    <h1>Android extensions with Suwayomi</h1>
    <p class="lede">
      Use the Android manga extensions from Yorin on iPhone and desktop, through a small server you run
      yourself.
    </p>
    <p class="updated">Last updated 4 December 2026</p>
  </header>

  <div class="prose">
    <h2>What it is, and why</h2>
    <p>
      Most manga sources are written as Android extensions. Yorin for Android can run them directly, but an
      iPhone or a computer can't. <a href="https://github.com/Suwayomi/Suwayomi-Server" rel="noopener">
        Suwayomi-Server
      </a>
      (formerly Tachidesk) is a free, open-source server that runs those extensions on a machine you own. Yorin
      connects to it, and every source installed on the server appears in Yorin like any other source: browse, search,
      add titles to your library, get chapter updates and read in Yorin’s reader.
    </p>
    <p>
      Yorin only ever talks to your server. Nothing goes through Yorin’s own services, and the server’s
      address and password stay on your device.
    </p>
    <p>
      <strong>Personal use only.</strong> Suwayomi and Yorin host no content. Extensions are third-party code you
      choose to install. Only read content you have the rights to, and follow the laws where you live and the terms
      of the sites involved. Don’t share your server with other people.
    </p>

    <h2>Where to run it</h2>
    <h3>Your own PC or Mac</h3>
    <p>
      The simplest option. Either install Docker and use the setup below, or download the bundle for Windows,
      macOS or Linux from the
      <a href="https://github.com/Suwayomi/Suwayomi-Server/releases" rel="noopener">
        Suwayomi-Server releases
      </a>
      (it includes everything it needs). There is also a plain <code>.jar</code>, which needs Java 21 or
      newer:
      <code>java -jar Suwayomi-Server-vX.Y.Z.jar</code>. The server only answers while the computer is on.
    </p>
    <h3>A NAS with Docker</h3>
    <p>
      Synology, QNAP, Unraid, TrueNAS and similar run Docker containers, and a NAS is usually on all the time.
      Use the Docker setup below (Container Manager, Portainer and Coolify all accept a Compose file).
    </p>
    <h3>A free cloud server (Oracle Cloud Always Free)</h3>
    <p>
      Oracle’s Always Free tier includes an ARM virtual machine (Ampere A1) that runs Suwayomi’s Docker image
      well. Two things to know: Oracle may reclaim Always Free instances that stay idle for a long time, so
      keep backups of your server’s data folder; and the free tier’s storage is limited to 200 GB in total,
      which is plenty for the server but not for large downloads. Don’t open its port to the internet; use
      Tailscale (below) instead.
    </p>

    <h2>Set it up with Docker</h2>
    <p>
      Suwayomi publishes the image <code>ghcr.io/suwayomi/suwayomi-server</code>. Use the <code>stable</code>
      tag; <code>preview</code> has the newest changes and can break. Save this as
      <code>compose.yaml</code> in an empty folder and run <code>docker compose up -d</code>:
    </p>
    <pre><code>{compose}</code></pre>
    <ul>
      <li>
        <strong>Port 4567</strong> is the server’s web page and the address Yorin connects to.
      </li>
      <li>
        <strong>The volume</strong> keeps the server’s database, extensions and settings in the
        <code>suwayomi</code> folder next to the file. Back it up.
      </li>
      <li>
        <strong>AUTH_MODE=basic_auth</strong> with <code>AUTH_USERNAME</code> and <code>AUTH_PASSWORD</code>
        turns the password on. Yorin supports this mode (or no password on a server only you can reach). The other
        modes, <code>simple_login</code> and <code>ui_login</code>, are for the web page and don’t work with
        Yorin yet.
      </li>
      <li>
        <code>BIND_IP</code> and <code>BIND_PORT</code> change the address the server listens on inside the container;
        the defaults are fine for Docker.
      </li>
      <li>
        <strong>Extension repositories:</strong> open the server’s web page (<code>
          http://&lt;server&gt;:4567
        </code>), go to Settings › Browse and add the repository you want to use; the extensions list then
        fills in. You can also set them up front with <code>EXTENSION_STORES</code> (a JSON list of repository index
        URLs).
      </li>
    </ul>
    <h3>Optional: FlareSolverr</h3>
    <p>
      Some sites sit behind Cloudflare’s browser check. FlareSolverr runs a headless browser that passes it
      for the server. Add it to the same Compose file:
    </p>
    <pre><code>{flaresolverr}</code></pre>
    <h3>Coolify</h3>
    <p>
      In Coolify, create a new resource from a Docker Compose file and paste the file above. Keep the volume,
      set the three <code>AUTH_</code> variables in Coolify’s environment settings, and don’t give it a public domain
      unless you have to (see the next section).
    </p>

    <h2>Keep it private</h2>
    <ul>
      <li>
        <strong>Turn the password on</strong> (<code>AUTH_MODE=basic_auth</code>) on anything other than a
        server only you can reach.
      </li>
      <li>
        <strong>Never expose the server to the internet without a password.</strong> Anyone who finds it could use
        it and install extensions on it.
      </li>
      <li>
        <strong>Prefer Tailscale.</strong> <a href="https://tailscale.com" rel="noopener">Tailscale</a> puts
        your phone, computer and server on a private network. Install it on the server and on your devices,
        and connect Yorin to the server’s Tailscale address (for example <code>http://100.x.y.z:4567</code>).
        Nothing has to be opened on your router, and it works away from home.
      </li>
      <li>
        If you do publish it on a domain, put it behind HTTPS (a reverse proxy such as Caddy, or Coolify’s
        own), so the password isn’t sent in the clear.
      </li>
    </ul>

    <h2>Connect it in Yorin</h2>
    <ol>
      <li>Open <strong>Sources › Your servers &amp; folders</strong> and tap <strong>Add server</strong>.</li>
      <li>Choose <strong>Suwayomi</strong>.</li>
      <li>
        Enter a name if you like, the server address (for example <code>192.168.1.20:4567</code> at home or the
        Tailscale address), and the username and password if you turned them on.
      </li>
      <li>
        Tap <strong>Test connection</strong>; it shows the server’s version when everything is right. Then tap
        <strong>Add server</strong>.
      </li>
      <li>
        Open the server to see its sources, or manage its extensions under <strong>Extensions</strong>. Its
        sources also show in Browse with your other sources. Titles you add go into your manga library and
        update with it.
      </li>
    </ol>
    <p>
      Something not working? Check that the server’s web page opens in your phone’s browser at the same
      address, and ask on <a href="https://discord.gg/T8rUAeHfu2" rel="noopener">Discord</a>.
    </p>
  </div>
</div>

<style>
  .page {
    padding-top: clamp(32px, 6vw, 72px);
  }
  .head {
    display: grid;
    gap: var(--space-4);
    max-width: 720px;
    margin-bottom: var(--space-6);
  }
  h1 {
    font-size: clamp(38px, 5.6vw, 60px);
    letter-spacing: -0.035em;
  }
  .updated {
    font-size: 14px;
    color: var(--color-text-3);
  }
  .prose ol {
    padding-left: 1.2em;
    margin-bottom: var(--space-4);
  }
  .prose ol li {
    margin-bottom: var(--space-2);
  }
  .prose code {
    font-size: 0.92em;
    padding: 1px 5px;
    border-radius: 6px;
    background: var(--color-fill);
    color: var(--color-text);
  }
  .prose pre {
    margin-bottom: var(--space-4);
    padding: var(--space-4);
    border-radius: var(--radius-md);
    background: var(--color-fill);
    border: 1px solid var(--color-hairline);
    overflow-x: auto;
    max-width: 100%;
  }
  .prose pre code {
    padding: 0;
    background: none;
    font-size: 13px;
    line-height: 1.5;
    white-space: pre;
  }
</style>
