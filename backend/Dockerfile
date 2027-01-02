FROM gradle:jdk25-alpine AS build
WORKDIR /app
COPY settings.gradle build.gradle ./
COPY src ./src
RUN --mount=type=cache,target=/root/.gradle gradle bootJar --no-daemon -x test -x processAot -x compileAotJava -x processAotResources -x aotClasses -Dorg.gradle.jvmargs="-Xmx512m" \
    && java -Djarmode=tools -jar /app/build/libs/*.jar extract --layers --launcher --destination /app/extracted

FROM eclipse-temurin:25-jre
RUN apt-get update && apt-get install -y --no-install-recommends bash osmium-tool \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --system appgroup && useradd --system --gid appgroup appuser
WORKDIR /app
COPY --from=build --chown=appuser:appgroup /app/extracted/dependencies/ ./
COPY --from=build --chown=appuser:appgroup /app/extracted/spring-boot-loader/ ./
COPY --from=build --chown=appuser:appgroup /app/extracted/snapshot-dependencies/ ./
COPY --from=build --chown=appuser:appgroup /app/extracted/application/ ./
USER appuser
EXPOSE 8080
ENTRYPOINT ["java", "-XX:+UseContainerSupport", "-XX:InitialRAMPercentage=25.0", "-XX:MaxRAMPercentage=75.0", "-XX:+ExitOnOutOfMemoryError", "-Djava.net.preferIPv4Stack=true", "-Dspring.main.lazy-initialization=true", "org.springframework.boot.loader.launch.JarLauncher"]
