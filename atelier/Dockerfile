# L'Ardoise sur un serveur : Node, un Chromium sans fenêtre (répéter et photographier les tableaux), pdftoppm.
# Le contexte est la racine du dépôt : le tableau, les outils de dessin et le guide sont ceux de l'app.
FROM node:24-bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends chromium poppler-utils fonts-dejavu-core fonts-noto-color-emoji tini && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY assets/ardoise/ ./
COPY atelier/package.json atelier/*.js ./
COPY atelier/bin ./bin
COPY atelier/web ./web
ENV NODE_ENV=production NODE_NO_WARNINGS=1 ARDOISE_CHROME=chromium ARDOISE_CHROME_OPTIONS="--no-sandbox --disable-dev-shm-usage" ARDOISE_ECOUTE=0.0.0.0 HOME=/tmp \
    ARDOISE_SEANCES=/data/seances ARDOISE_ELEVE=/data/eleve ARDOISE_OUTILS=/data/outils ARDOISE_OUTILS_LIVRES=/app/outils ARDOISE_CONFIG=/data/config ARDOISE_NOTES=/data/notes \
    ARDOISE_COURS=/cours ARDOISE_LIEN_PROF=/lien/serveur.json
USER 1000:1000
EXPOSE 7420
HEALTHCHECK --interval=10s --timeout=5s --start-period=30s CMD node -e "fetch('http://127.0.0.1:7420/web/style.css').then(r=>process.exit(r.ok?0:1),()=>process.exit(1))"
ENTRYPOINT ["tini", "--", "node", "serveur.js"]
