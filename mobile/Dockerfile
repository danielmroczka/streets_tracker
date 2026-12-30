ARG FLUTTER_IMAGE=ghcr.io/cirruslabs/flutter:stable
FROM ${FLUTTER_IMAGE} AS build
ARG API_URL=/api/v1
WORKDIR /app
COPY pubspec.yaml pubspec.lock* ./
RUN --mount=type=cache,target=/root/.pub-cache flutter pub get
COPY lib ./lib
COPY web ./web
COPY analysis_options.yaml ./
RUN --mount=type=cache,target=/root/.pub-cache flutter build web --release --no-wasm-dry-run --dart-define=API_URL=${API_URL} \
    && find /app/build/web -type f \( -name '*.js' -o -name '*.wasm' -o -name '*.css' -o -name '*.json' -o -name '*.svg' \) -exec gzip -k -6 {} +

FROM nginx:alpine
COPY nginx.conf /etc/nginx/conf.d/default.conf
RUN printf '#!/bin/sh\nNS=$(awk "/^nameserver/{print \\$2; exit}" /etc/resolv.conf)\n[ -n "$NS" ] && sed -i "s/resolver 127\\.0\\.0\\.11/resolver ${NS}/" /etc/nginx/conf.d/default.conf\n' > /docker-entrypoint.d/10-resolver.sh \
    && chmod +x /docker-entrypoint.d/10-resolver.sh
COPY --from=build /app/build/web /usr/share/nginx/html
EXPOSE 80
CMD ["nginx", "-g", "daemon off;"]
