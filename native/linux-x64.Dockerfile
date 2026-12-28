FROM debian:bookworm-slim AS build
RUN apt-get update && apt-get install -y --no-install-recommends \
    cmake g++ ca-certificates curl make perl ninja-build && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY openssl.sha256 .
RUN set -eu; archive=$(awk '{print $2}' openssl.sha256); \
    curl -fsSL --retry 3 -o "$archive" \
      "https://github.com/openssl/openssl/releases/download/${archive%.tar.gz}/$archive"; \
    sha256sum -c openssl.sha256; tar -xzf "$archive"; cd "${archive%.tar.gz}"; \
    ./Configure no-shared no-tests no-apps no-module --prefix=/opt/openssl \
      --openssldir=/etc/ssl --libdir=lib; make -j4; make install_sw
ENV OPENSSL_ROOT_DIR=/opt/openssl
COPY CMakeLists.txt .
COPY include/ include/
COPY src/ src/
COPY test/ test/
RUN test "$(getconf GNU_LIBC_VERSION)" = "glibc 2.36" && \
    cmake -S . -B /build -G Ninja -DBUILD_TESTING=ON -DCMAKE_BUILD_TYPE=Release && \
    cmake --build /build && ctest --test-dir /build --output-on-failure

FROM scratch
COPY --from=build /build/libmssql_tls.so /libmssql_tls.so
