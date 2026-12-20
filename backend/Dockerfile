FROM gradle:jdk21-alpine AS build
WORKDIR /app
COPY settings.gradle build.gradle ./
# Cache Gradle dependencies separately from source code for fast incremental rebuilds
RUN gradle dependencies --no-daemon || true
COPY src ./src
RUN gradle bootJar --no-daemon -x test

FROM eclipse-temurin:21-jdk-alpine AS jre-build
RUN apk add --no-cache binutils && \
    jlink \
      --add-modules java.base,java.logging,java.naming,java.sql,java.desktop,java.management,java.security.jgss,java.instrument,java.xml,jdk.unsupported,jdk.crypto.ec,java.net.http \
      --strip-debug \
      --no-man-pages \
      --no-header-files \
      --compress=zip-6 \
      --output /jre

FROM alpine:3.20
WORKDIR /app
COPY --from=jre-build /jre /opt/java
ENV PATH="/opt/java/bin:${PATH}"
COPY --from=build /app/build/libs/*.jar app.jar
EXPOSE 8080
ENTRYPOINT ["java", "-XX:+UseContainerSupport", "-XX:MaxRAMPercentage=75.0", "-jar", "/app/app.jar"]
