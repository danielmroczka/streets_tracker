FROM gradle:jdk25-alpine AS build
WORKDIR /app
COPY settings.gradle build.gradle ./
# Cache Gradle dependencies separately from source code for fast incremental rebuilds
RUN --mount=type=cache,target=/root/.gradle gradle dependencies --no-daemon || true
COPY src ./src
RUN --mount=type=cache,target=/root/.gradle gradle bootJar --no-daemon -x test

FROM eclipse-temurin:25-jre-alpine
RUN addgroup -S appgroup && adduser -S appuser -G appgroup
WORKDIR /app
COPY --from=build --chown=appuser:appgroup /app/build/libs/*.jar app.jar
USER appuser
EXPOSE 8080
ENTRYPOINT ["java", "-XX:+UseContainerSupport", "-XX:InitialRAMPercentage=25.0", "-XX:MaxRAMPercentage=75.0", "-XX:+ExitOnOutOfMemoryError", "-Djava.net.preferIPv4Stack=true", "-jar", "/app/app.jar"]
