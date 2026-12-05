# Build context: ./backend
FROM node:22-slim AS build
RUN apt-get update && apt-get install -y --no-install-recommends openssl && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY package*.json ./
RUN npm ci
COPY prisma ./prisma
RUN npx prisma generate
COPY tsconfig*.json ./
COPY src ./src
RUN npm run build

FROM node:22-slim
RUN apt-get update && apt-get install -y --no-install-recommends openssl && rm -rf /var/lib/apt/lists/*
ENV NODE_ENV=production
WORKDIR /app
COPY package*.json ./
RUN npm ci --omit=dev
# prisma CLI is a devDependency; install it separately so `migrate deploy` works at start-up.
RUN npm install --no-save prisma@^6
COPY prisma ./prisma
RUN npx prisma generate
COPY --from=build /app/dist ./dist
# Phase 13: verified clinical reference data (read at start-up via CLINICAL_REFERENCE_PATH).
COPY data ./data
USER node
EXPOSE 4000
CMD ["sh", "-c", "npx prisma migrate deploy && node dist/server.js"]
