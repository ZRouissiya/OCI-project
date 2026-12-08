FROM --platform=$BUILDPLATFORM eclipse-temurin:21-jdk AS build
WORKDIR /workspace
COPY . .
RUN --mount=type=cache,target=/root/.m2,sharing=locked chmod +x mvnw && ./mvnw -B -q -pl config-service -DskipTests package

FROM eclipse-temurin:21-jre
WORKDIR /app
COPY --from=build /workspace/config-service/target/config-service-0.0.1-SNAPSHOT.jar app.jar
COPY config-repo /config-repo
EXPOSE 9999
ENTRYPOINT ["java", "-jar", "app.jar"]
