# SpeedMoney API (and the document worker: run the same image with `node src/documents/worker.js`).
FROM node:22-slim AS deps
WORKDIR /app
COPY package.json package-lock.json ./
# puppeteer downloads Chrome; the worker image needs it, the API does not (set PUPPETEER_SKIP_DOWNLOAD=false for the worker build).
ENV PUPPETEER_SKIP_DOWNLOAD=true
RUN npm ci --omit=dev

FROM node:22-slim
ENV NODE_ENV=production PORT=8080
WORKDIR /app
COPY --from=deps /app/node_modules ./node_modules
COPY package.json ./
COPY src ./src
ARG GIT_COMMIT=unknown
ENV GIT_COMMIT=$GIT_COMMIT
USER node
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=3s CMD node -e "fetch('http://127.0.0.1:'+process.env.PORT+'/health/live').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"
CMD ["node", "src/server.js"]
