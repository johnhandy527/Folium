FROM node:22-alpine

ENV PORT=7777 \
    HOST=0.0.0.0

WORKDIR /app
COPY package.json relay.js ./

EXPOSE 7777
CMD ["node", "relay.js"]
