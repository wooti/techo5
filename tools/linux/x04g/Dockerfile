# The Linux the x04g images are built in (build-images.sh): the repository's build scripts need user
# namespaces, an armv7 C cross-compiler and e2fsprogs, which a Mac or Windows host does not have.
# Alpine's apk.static, which the rootfs build runs, is x86_64, hence the platform.
FROM --platform=linux/amd64 golang:1.25-bookworm
RUN apt-get update && apt-get install -y --no-install-recommends \
	gcc-arm-linux-gnueabi libc6-dev-armel-cross e2fsprogs python3 git cpio gzip xz-utils util-linux ca-certificates \
	&& rm -rf /var/lib/apt/lists/*
