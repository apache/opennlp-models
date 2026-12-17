/*
 * Licensed to the Apache Software Foundation (ASF) under one or more
 * contributor license agreements.  See the NOTICE file distributed with
 * this work for additional information regarding copyright ownership.
 * The ASF licenses this file to you under the Apache License, Version 2.0
 * (the "License"); you may not use this file except in compliance with
 * the License.  You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */
package org.apache.opennlp;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.HexFormat;
import java.util.List;
import java.util.Properties;
import java.util.jar.JarEntry;
import java.util.jar.JarFile;
import java.util.regex.Pattern;
import java.util.stream.Stream;

/**
 * Simple validator run via Maven to check the produced JAR files for validity.
 */
public class ModelValidator {

  private static final String MODEL_INDEX = "META-INF/opennlp/models.properties";

  public static void main(String[] args) {
    if (args.length != 1) {
      throw new IllegalArgumentException("This tool expects at least one argument");
    }
    System.err.println("Executing basic model validation checks.");

    final Path testBaseDir = Path.of(args[0]);
    final Path projectDir = testBaseDir.getParent();
    final List<String> expectedModels = getExpectedModels();

    final String pattern = "opennlp-models.*\\.jar";

    final List<Path> availableModelJars = getAvailableModelJars(pattern, testBaseDir, projectDir);

    if (expectedModels.size() != availableModelJars.size()) {
      throw new IllegalArgumentException("Detected a mismatch between " +
          "expected and available models! " +
          "Expected: " + expectedModels.size() +
          "; Actual: " + availableModelJars.size());
    }

    for (Path availableJar : availableModelJars) {
      validateIndex(availableJar);
    }

    for (String model : expectedModels) {
      final boolean found = availableModelJars.stream()
          .anyMatch(availableJar -> isModelInJar(availableJar, model));
      if (!found) {
        throw new IllegalArgumentException(
            "Expected model '" + model + "' could not be found inside the generated JAR files!");
      }
    }
    System.err.println("Validated " + expectedModels.size() + " models in "
        + availableModelJars.size() + " JAR files.");
  }

  /**
   * Checks that the jar contains the model index ({@value #MODEL_INDEX}) and that every model
   * in the jar has an entry in it with its language and the SHA-256 of the model file.
   *
   * @param jarFilePath The model jar to check.
   * @throws IllegalArgumentException Thrown if the index is missing or does not describe the models.
   */
  public static void validateIndex(Path jarFilePath) {
    try (JarFile jarFile = new JarFile(jarFilePath.toFile())) {
      final JarEntry indexEntry = jarFile.getJarEntry(MODEL_INDEX);
      if (indexEntry == null) {
        throw new IllegalArgumentException(jarFilePath + " does not contain " + MODEL_INDEX);
      }
      final Properties index = new Properties();
      try (InputStream in = jarFile.getInputStream(indexEntry)) {
        index.load(in);
      }
      final List<JarEntry> models = jarFile.stream()
          .filter(entry -> entry.getName().endsWith(".bin")).toList();
      if (models.isEmpty()) {
        throw new IllegalArgumentException(jarFilePath + " does not contain a model");
      }
      for (JarEntry model : models) {
        final String name = model.getName();
        if (index.getProperty(name + ".language") == null) {
          throw new IllegalArgumentException(MODEL_INDEX + " of " + jarFilePath
              + " has no language for " + name);
        }
        final String sha256;
        try (InputStream in = jarFile.getInputStream(model)) {
          sha256 = sha256(in);
        }
        if (!sha256.equals(index.getProperty(name + ".sha256"))) {
          throw new IllegalArgumentException(MODEL_INDEX + " of " + jarFilePath
              + " has a wrong SHA-256 for " + name);
        }
      }
    } catch (IOException e) {
      throw new RuntimeException("Failed to read the JAR file: " + jarFilePath, e);
    }
  }

  private static String sha256(InputStream in) throws IOException {
    try {
      final MessageDigest digest = MessageDigest.getInstance("SHA-256");
      final byte[] buffer = new byte[8192];
      int read;
      while ((read = in.read(buffer)) != -1) {
        digest.update(buffer, 0, read);
      }
      return HexFormat.of().formatHex(digest.digest());
    } catch (NoSuchAlgorithmException e) {
      throw new IllegalStateException(e);
    }
  }

  public static boolean isModelInJar(Path jarFilePath, String expectedModel) {
    try (JarFile jarFile = new JarFile(jarFilePath.toFile())) {
      return jarFile.stream()
          .anyMatch(entry -> entry.getName().equals(expectedModel));
    } catch (IOException e) {
      throw new RuntimeException("Failed to read the JAR file: " + jarFilePath, e);
    }
  }

  private static List<Path> getAvailableModelJars(String pattern, Path testDir, Path projectDir) {
    final Pattern regexPattern = Pattern.compile(pattern);
    try (Stream<Path> stream = Files.walk(projectDir)) {
      return stream
              .filter(Files::isRegularFile)
              .filter(path -> !path.startsWith(testDir))
              // only the jars built by the modules, not the copies in target/reference (maven-artifact-plugin)
              // and in target/checkout of the root module (maven-release-plugin)
              .filter(path -> path.getParent().endsWith("target"))
              .filter(path -> !path.startsWith(projectDir.resolve("target")))
              // the training modules contain code, not models
              .filter(path -> !path.startsWith(projectDir.resolve("opennlp-models-training")))
              .filter(path -> regexPattern.matcher(path.getFileName().toString()).matches())
              .filter(path -> !path.getFileName().toString().contains("javadoc"))  // Exclude files containing "javadoc"
              .filter(path -> !path.getFileName().toString().contains("source"))  // Exclude files containing "source"
              .toList();
    } catch (IOException e) {
      throw new RuntimeException(e);
    }
  }

  private static List<String> getExpectedModels() {
    try (InputStream inputStream = Thread.currentThread().getContextClassLoader().getResourceAsStream("expected-models.txt")) {
      if (inputStream == null) {
        throw new IllegalArgumentException("Expected model file could not be found!");
      }

      try (BufferedReader reader = new BufferedReader(new InputStreamReader(inputStream))) {
        return reader.lines()
            .filter(line -> !line.startsWith("#") && !line.trim().isEmpty())
            .toList();
      }
    } catch (IOException e) {
      throw new RuntimeException(e);
    }
  }
}
