FROM node:24-bookworm-slim AS build
WORKDIR /app

COPY package.json package-lock.json ./
RUN npm ci

COPY vite.config.mjs ./
COPY web ./web
COPY server ./server

RUN node --check server/web-app-routes.mjs && node --check server/migrate-web-apps.mjs && node --test server/web-app-routes.test.mjs && npm run check && npm run build
RUN node --check server/billing-routes.mjs && node --check server/verify-billing-schema.mjs && node --check server/configure-square-secret.mjs && node --test server/billing-routes.test.mjs && node --test server/square-accounts-errors.test.mjs
RUN node --check server/community-routes.mjs && node --check server/verify-community-schema.mjs && node --test server/community-routes.test.mjs
RUN node --check server/tmdb-discovery.mjs && node --test server/tmdb-discovery.test.mjs
RUN node --check server/household-controls.mjs && node --test server/household-controls.test.mjs
RUN node --check server/media-cache-stores.mjs && node --test server/media-cache-stores.test.mjs
RUN node --check server/subtitle-library.mjs && node --test server/subtitle-library.test.mjs
RUN node --check server/jellyfin-subtitle-import.mjs && node --test server/jellyfin-subtitle-import.test.mjs
RUN node --check server/subtitle-routes.mjs && node --test server/subtitle-routes.test.mjs
RUN node --check server/profile-state-merge.mjs && node --test server/profile-state-merge.test.mjs
RUN node --check server/profile-sync-routes.mjs && node --check server/verify-profile-sync-schema.mjs && node --test server/profile-sync.test.mjs
RUN node --check server/listening-session-routes.mjs && node --check server/verify-listening-session-schema.mjs && node --test server/listening-session-routes.test.mjs
RUN node --check server/moodist-bridge.js && node --check server/moodist-bridge-route.mjs && node --test server/moodist-bridge-route.test.mjs
RUN node --check server/hub-tv-routes-sports.mjs && node --test server/hub-tv-routes-sports.test.mjs
RUN node --check server/mavae-street.mjs && node --test server/mavae-street.test.mjs && node --check server/hub-tv-routes.mjs && node --test server/hub-tv-routes.test.mjs
RUN node --check server/sound-routes.mjs && node --test server/sound-hub.test.mjs
RUN node --check server/dvr-routes.mjs && node --check server/dvr-recorder.mjs && node --check server/dvr-store.mjs && node --test server/dvr-routes.test.mjs
RUN node --check server/media-library-routes.mjs && node --test server/media-library-catalog-version.test.mjs
RUN node --check server/catalog-cache.mjs && node --test server/catalog-cache.test.mjs
RUN node --check server/stream-proxy.mjs && node --test server/stream-proxy.test.mjs
RUN node --check server/ai-routes.mjs && node --check server/ai-provider.mjs && node --check server/ai-planner.mjs && node --test server/ai-routes.test.mjs && node --test server/ai-planner.test.mjs && node --test server/ai-registration.test.mjs
RUN node --check server/account-routes.mjs && node --check server/account-mailer.mjs && node --check server/account-web/join.js && node --test server/account-routes.test.mjs && node --check server/hub-mavae-routes.mjs && node --test server/hub-mavae-routes.test.mjs && node --check server/mavae-voice.mjs && node --check server/mavae-persona.mjs && node --test server/mavae-voice.test.mjs && node --check server/mavae-lessons.mjs && node --test server/mavae-lessons.test.mjs && node --check server/home-assistant.mjs && node --test server/home-assistant.test.mjs && node --check server/ears.mjs && node --test server/ears.test.mjs && node --check server/mavae-journal.mjs && node --test server/mavae-journal.test.mjs
RUN node --check server/watch-party-routes.mjs && node --check server/watch-party-relay.mjs && node --check server/watch-party-web/watch.js && node --test server/watch-party-routes.test.mjs
RUN node --check server/mavae-study.mjs && node --check server/mavae-study-routes.mjs && node --check server/verify-mavae-study-schema.mjs && node --test server/mavae-books.test.mjs server/mavae-stories.test.mjs server/mavae-teacher.test.mjs server/mavae-study.test.mjs server/mavae-study-hub.test.mjs
RUN npm prune --omit=dev

FROM node:24-bookworm-slim
ENV NODE_ENV=production
WORKDIR /app

RUN apt-get update \
  && apt-get install -y --no-install-recommends smbclient ffmpeg \
  && rm -rf /var/lib/apt/lists/*

COPY --from=build /app/package.json ./
COPY --from=build /app/node_modules ./node_modules
COPY --from=build /app/server ./server
COPY --from=build /app/dist ./dist
COPY web-app ./web-app

RUN mkdir -p /recordings && chown node:node /recordings
VOLUME ["/recordings"]
EXPOSE 3000
CMD ["node", "server/index.mjs"]

# Millitop candidate runtime read permissions
RUN chmod -R a+rX /app
