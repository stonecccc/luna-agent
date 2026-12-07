FROM node:22-alpine

WORKDIR /app

# Install production dependencies only
COPY package.json package-lock.json ./
RUN npm ci --omit=dev && npm cache clean --force

# Copy relay runtime source
COPY src ./src

# Prepare writable config storage for optional /api/luna-config persistence
RUN mkdir -p /app/data/config && chown -R node:node /app

USER node

ENV NODE_ENV=production \
    PI_LINK_HOST=0.0.0.0 \
    PI_LINK_PORT=18106 \
    PI_LINK_PROXY_MODE=1 \
    PI_LINK_CONFIG_DIR=/app/data/config

EXPOSE 18106

HEALTHCHECK --interval=15s --timeout=5s --start-period=10s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:' + (process.env.PI_LINK_PORT || 18106) + '/pi-link/health').then(r => process.exit(r.ok ? 0 : 1)).catch(() => process.exit(1))"

CMD ["node", "src/main.mjs"]
