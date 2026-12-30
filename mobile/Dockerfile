FROM ghcr.io/cirruslabs/flutter:stable AS build
ARG API_URL=/api/v1
WORKDIR /app
COPY pubspec.yaml pubspec.lock* ./
RUN flutter pub get
COPY lib ./lib
COPY web ./web
COPY analysis_options.yaml ./
RUN flutter build web --release --no-wasm-dry-run --dart-define=API_URL=${API_URL}

FROM nginx:alpine
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/build/web /usr/share/nginx/html
EXPOSE 80
CMD ["nginx", "-g", "daemon off;"]
