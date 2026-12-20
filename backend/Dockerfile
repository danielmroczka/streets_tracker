FROM gradle:jdk21-alpine AS build
WORKDIR /app
COPY settings.gradle build.gradle ./
# Cache Gradle dependencies separately from source code for fast incremental rebuilds
RUN gradle dependencies --no-daemon || true
COPY src ./src
RUN gradle bootJar --no-daemon -x test

FROM eclipse-temurin:21-jre-alpine
WORKDIR /app
COPY --from=build /app/build/libs/*.jar app.jar
EXPOSE 8080
ENTRYPOINT ["java", "-XX:+UseContainerSupport", "-XX:MaxRAMPercentage=75.0", "-Djava.net.preferIPv4Stack=true", "-jar", "/app/app.jar"]
