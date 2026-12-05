---
title: "Spring Boot 3 文件上传的五个坑"
subtitle: "Five file-upload pitfalls in Spring Boot 3"
slug: "spring-upload"
date: 2026-11-30T22:00:00+08:00
lang: zh
summary: "一个上传接口改了一下午。踩过的都记下来，省得下次再踩。"
minutes: 9
words: "2,400"
tags: ["Java", "后端"]
---

上周给一个内部系统加附件上传，本以为是个半小时的活，结果从下午三点改到七点。

不是多难的技术，而是每个坑都藏得很浅——浅到你不会去查文档，直到它在测试环境炸给你看。这里按我踩的顺序记一遍，代码都是 Spring Boot 3（`jakarta.*`）可直接用的。

## 一、默认只让传 1 MB

Spring Boot 的 multipart 默认限制是单文件 1 MB、单次请求 10 MB。超过直接抛 `MaxUploadSizeExceededException`，前端拿到的是一个没有说明的 500。

先在配置里把上限说清楚，别指望默认值：

```yaml
spring:
  servlet:
    multipart:
      max-file-size: 10MB
      max-request-size: 20MB
      # 超过这个大小会写到临时文件，不再放内存
      file-size-threshold: 1MB
      location: ${java.io.tmpdir}
```

然后把异常翻译成 413，让调用方知道发生了什么：

```java
@RestControllerAdvice
public class UploadExceptionHandler {

    @ExceptionHandler(MaxUploadSizeExceededException.class)
    @ResponseStatus(HttpStatus.PAYLOAD_TOO_LARGE)
    public Map<String, String> tooLarge(MaxUploadSizeExceededException e) {
        return Map.of("error", "文件超过大小限制");
    }
}
```

## 二、别相信 getOriginalFilename()

这个方法返回的是客户端传上来的字符串，可以是 `../../etc/passwd`，也可以是带 `%00` 的截断名。我第一版直接拿它拼路径，测试同事传了个带 `../` 的文件名，文件就写到了上传目录外面。

正确做法是只取扩展名，文件名自己生成，并且校验最终路径没有逃出根目录：

```java
private static final Set<String> ALLOWED =
    Set.of("jpg", "jpeg", "png", "pdf", "zip");

public StoredFile save(MultipartFile file) throws IOException {
    String ext = StringUtils.getFilenameExtension(file.getOriginalFilename());
    ext = ext == null ? "" : ext.toLowerCase(Locale.ROOT);

    if (!ALLOWED.contains(ext)) {
        throw new IllegalArgumentException("不支持的文件类型");
    }

    Path root = Paths.get(uploadDir).toAbsolutePath().normalize();
    Path target = root.resolve(UUID.randomUUID() + "." + ext).normalize();

    if (!target.startsWith(root)) {
        throw new SecurityException("非法路径");
    }

    try (InputStream in = file.getInputStream()) {
        Files.copy(in, target, StandardCopyOption.REPLACE_EXISTING);
    }
    return new StoredFile(target.getFileName().toString(), file.getSize());
}
```

注意 `normalize()` 只处理 `..`，符号链接要另外用 `toRealPath()` 校验。如果目录是用户可写的，这一步不能省。

## 三、中文文件名下载变乱码

上传时文件名会丢，下载时又乱码。原因是 `Content-Disposition` 里的 `filename=` 按 ISO-8859-1 解析，中文直接变成问号。

用 RFC 5987 的 `filename*`，并且把空格编码对：

```java
@GetMapping("/files/{name}")
public ResponseEntity<Resource> download(@PathVariable String name) {
    Resource file = storage.load(name);
    String encoded = URLEncoder.encode(name, StandardCharsets.UTF_8)
            .replace("+", "%20");

    return ResponseEntity.ok()
        .header(HttpHeaders.CONTENT_DISPOSITION,
                "attachment; filename*=UTF-8''" + encoded)
        .contentType(MediaType.APPLICATION_OCTET_STREAM)
        .body(file);
}
```

## 四、transferTo 之后临时文件还在

`MultipartFile.transferTo()` 看着方便，但容器会把大文件先落到临时目录，处理完不一定会删。我们那台机器跑了两周，`/tmp` 里堆了 40 多个 G。

我的做法是统一用流拷贝，并且业务处理完立刻清理：

```java
public void upload(MultipartFile file) throws IOException {
    Path tmp = Files.createTempFile("upload-", ".part");
    try {
        file.transferTo(tmp);
        // 校验、压缩、转存都在这里做
        imageProcessor.shrink(tmp);
        storage.move(tmp, targetName(file));
    } finally {
        Files.deleteIfExists(tmp);
    }
}
```

如果你用的是云存储，别把整个文件读进 `byte[]`。10 MB 的文件并发 20 个，堆就下去了。用 `file.getInputStream()` 直接流式上传。

## 五、同名覆盖和重复上传

用 UUID 命名能避免覆盖，但用户重复点两次"提交"，还是会存两份。我的处理很简单：先算内容的 SHA-256，在数据库里对 `(owner_id, sha256)` 建唯一索引，重复就直接返回已有记录。

```java
String sha256 = DigestUtils.sha256Hex(file.getInputStream());

try {
    return repository.save(new Attachment(ownerId, sha256, path));
} catch (DataIntegrityViolationException e) {
    // 并发下唯一索引兜底，直接把已存在的那条返回
    return repository.findByOwnerIdAndSha256(ownerId, sha256)
            .orElseThrow();
}
```

唯一索引是最后一道防线，不要只靠"先查再插"——两个请求同时查到"不存在"的时候，它救不了你。

## 最后

五个坑里，真正花时间的不是写代码，是想清楚边界：文件从哪来、能有多大、存到哪、谁清理、重复了怎么办。把这些写进接口文档，比多写几个 `@RequestParam` 有用。

如果你也在写上传，建议先做两件事：把大小限制显式配置出来，把文件名生成和路径校验收在一个类里。剩下的，等出问题再说。

<div class="post-end">
  写于周三晚上，广州。代码在生产跑了一周，暂时没炸。
  <span class="sign">— 胜屿</span>
</div>
