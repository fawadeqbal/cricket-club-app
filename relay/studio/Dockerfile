FROM node:22-bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg fonts-inter curl ca-certificates \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /app
# The strip's fonts: Inter (Debian) and Space Grotesk (Google Fonts).
RUN mkdir -p fonts && cp /usr/share/fonts/opentype/inter/Inter-*.otf fonts/ 2>/dev/null || true \
 && curl -fsSL -o fonts/SpaceGrotesk.ttf \
    "https://raw.githubusercontent.com/google/fonts/main/ofl/spacegrotesk/SpaceGrotesk%5Bwght%5D.ttf"
COPY package.json .
RUN npm install --omit=dev --no-audit --no-fund
COPY studio.js strip.js ./
USER node
CMD ["node", "studio.js"]
