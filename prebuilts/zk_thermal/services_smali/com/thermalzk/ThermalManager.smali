.class public final Lcom/thermalzk/ThermalManager;
.super Ljava/lang/Object;


# static fields
.field private static final BYTE_CACHE_INIT:I = 0x8

.field private static final DEFAULT_MODE:Ljava/lang/String; = "0"

.field private static final DELAY_FIRST_APPLY_MS:J = 0x3e8L

.field private static final DELAY_RELOAD_MS:J = 0x96L

.field private static final DELAY_REPEAT_MS:J = 0x7d0L

.field private static final MSG_APPLY_LOOP:I = 0x2

.field private static final MSG_APPLY_ONCE:I = 0x3

.field private static final MSG_RELOAD:I = 0x1

.field private static final READ_VERIFY_SIZE:I = 0x20

.field private static final SCONFIG_PATH:Ljava/lang/String; = "/sys/class/thermal/thermal_message/sconfig"

.field private static final SP_KEY_SHOW_SYS:Ljava/lang/String; = "show_system"

.field private static final TAG:Ljava/lang/String; = "ThermalZK"

.field private static final XML_BUFFER_SIZE:I = 0x1000

.field private static final XML_PATH:Ljava/lang/String; = "/data/user_de/0/com.android.settings/shared_prefs/ThermalConfig.xml"

.field private static volatile sInstance:Lcom/thermalzk/ThermalManager;


# instance fields
.field private final mByteCache:Ljava/util/HashMap;
    .annotation system Ldalvik/annotation/Signature;
        value = {
            "Ljava/util/HashMap",
            "<",
            "Ljava/lang/String;",
            "[B>;"
        }
    .end annotation
.end field

.field private mFastIOVerified:Z

.field private final mHandler:Landroid/os/Handler;

.field private final mModeMapRef:Ljava/util/concurrent/atomic/AtomicReference;
    .annotation system Ldalvik/annotation/Signature;
        value = {
            "Ljava/util/concurrent/atomic/AtomicReference",
            "<",
            "Landroid/util/ArrayMap",
            "<",
            "Ljava/lang/String;",
            "Ljava/lang/String;",
            ">;>;"
        }
    .end annotation
.end field

.field private mObserver:Landroid/os/FileObserver;

.field private mRafFile:Ljava/io/RandomAccessFile;

.field private mUseFastIO:Z

.field private final mVerifyBuf:[B


# direct methods
.method private constructor <init>()V
    .registers 6

    const/4 v4, 0x1

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    new-instance v0, Ljava/util/concurrent/atomic/AtomicReference;

    new-instance v1, Landroid/util/ArrayMap;

    invoke-direct {v1}, Landroid/util/ArrayMap;-><init>()V

    invoke-direct {v0, v1}, Ljava/util/concurrent/atomic/AtomicReference;-><init>(Ljava/lang/Object;)V

    iput-object v0, p0, Lcom/thermalzk/ThermalManager;->mModeMapRef:Ljava/util/concurrent/atomic/AtomicReference;

    new-instance v0, Ljava/util/HashMap;

    const/16 v1, 0x8

    invoke-direct {v0, v1}, Ljava/util/HashMap;-><init>(I)V

    iput-object v0, p0, Lcom/thermalzk/ThermalManager;->mByteCache:Ljava/util/HashMap;

    const/16 v0, 0x20

    new-array v0, v0, [B

    iput-object v0, p0, Lcom/thermalzk/ThermalManager;->mVerifyBuf:[B

    iput-boolean v4, p0, Lcom/thermalzk/ThermalManager;->mUseFastIO:Z

    const/4 v0, 0x0

    iput-boolean v0, p0, Lcom/thermalzk/ThermalManager;->mFastIOVerified:Z

    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mByteCache:Ljava/util/HashMap;

    const-string v1, "0"

    const-string v2, "0"

    sget-object v3, Ljava/nio/charset/StandardCharsets;->UTF_8:Ljava/nio/charset/Charset;

    invoke-virtual {v2, v3}, Ljava/lang/String;->getBytes(Ljava/nio/charset/Charset;)[B

    move-result-object v2

    invoke-virtual {v0, v1, v2}, Ljava/util/HashMap;->put(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;

    new-instance v0, Landroid/os/HandlerThread;

    const-string v1, "ThermalZK"

    const/16 v2, 0xa

    invoke-direct {v0, v1, v2}, Landroid/os/HandlerThread;-><init>(Ljava/lang/String;I)V

    invoke-virtual {v0}, Landroid/os/HandlerThread;->start()V

    new-instance v1, Lcom/thermalzk/ThermalManager$1;

    invoke-virtual {v0}, Landroid/os/HandlerThread;->getLooper()Landroid/os/Looper;

    move-result-object v0

    invoke-direct {v1, p0, v0}, Lcom/thermalzk/ThermalManager$1;-><init>(Lcom/thermalzk/ThermalManager;Landroid/os/Looper;)V

    iput-object v1, p0, Lcom/thermalzk/ThermalManager;->mHandler:Landroid/os/Handler;

    invoke-direct {p0}, Lcom/thermalzk/ThermalManager;->initFileObserver()V

    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mHandler:Landroid/os/Handler;

    invoke-virtual {v0, v4}, Landroid/os/Handler;->sendEmptyMessage(I)Z

    return-void
.end method

.method static synthetic access$000(Lcom/thermalzk/ThermalManager;)V
    .registers 1

    invoke-direct {p0}, Lcom/thermalzk/ThermalManager;->doReload()V

    return-void
.end method

.method static synthetic access$100(Lcom/thermalzk/ThermalManager;Ljava/lang/String;)V
    .registers 2

    invoke-direct {p0, p1}, Lcom/thermalzk/ThermalManager;->doApplyHybrid(Ljava/lang/String;)V

    return-void
.end method

.method static synthetic access$200(Lcom/thermalzk/ThermalManager;)Landroid/os/Handler;
    .registers 2

    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mHandler:Landroid/os/Handler;

    return-object v0
.end method

.method private closeRaf()V
    .registers 2

    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mRafFile:Ljava/io/RandomAccessFile;

    if-eqz v0, :cond_c

    :try_start_4
    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mRafFile:Ljava/io/RandomAccessFile;

    invoke-virtual {v0}, Ljava/io/RandomAccessFile;->close()V
    :try_end_9
    .catch Ljava/io/IOException; {:try_start_4 .. :try_end_9} :catch_d

    :goto_9
    const/4 v0, 0x0

    iput-object v0, p0, Lcom/thermalzk/ThermalManager;->mRafFile:Ljava/io/RandomAccessFile;

    :cond_c
    return-void

    :catch_d
    move-exception v0

    goto :goto_9
.end method

.method private doApplyFastIO(Ljava/lang/String;[B)V
    .registers 9

    const/4 v5, 0x1

    :try_start_1
    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mRafFile:Ljava/io/RandomAccessFile;

    if-nez v0, :cond_10

    new-instance v0, Ljava/io/RandomAccessFile;

    const-string v1, "/sys/class/thermal/thermal_message/sconfig"

    const-string v2, "rw"

    invoke-direct {v0, v1, v2}, Ljava/io/RandomAccessFile;-><init>(Ljava/lang/String;Ljava/lang/String;)V

    iput-object v0, p0, Lcom/thermalzk/ThermalManager;->mRafFile:Ljava/io/RandomAccessFile;

    :cond_10
    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mRafFile:Ljava/io/RandomAccessFile;

    const-wide/16 v2, 0x0

    invoke-virtual {v0, v2, v3}, Ljava/io/RandomAccessFile;->seek(J)V

    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mRafFile:Ljava/io/RandomAccessFile;

    invoke-virtual {v0, p2}, Ljava/io/RandomAccessFile;->write([B)V

    iget-boolean v0, p0, Lcom/thermalzk/ThermalManager;->mFastIOVerified:Z

    if-nez v0, :cond_73

    const/4 v0, 0x1

    iput-boolean v0, p0, Lcom/thermalzk/ThermalManager;->mFastIOVerified:Z

    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mRafFile:Ljava/io/RandomAccessFile;

    const-wide/16 v2, 0x0

    invoke-virtual {v0, v2, v3}, Ljava/io/RandomAccessFile;->seek(J)V

    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mRafFile:Ljava/io/RandomAccessFile;

    iget-object v1, p0, Lcom/thermalzk/ThermalManager;->mVerifyBuf:[B

    invoke-virtual {v0, v1}, Ljava/io/RandomAccessFile;->read([B)I

    move-result v0

    if-lez v0, :cond_74

    new-instance v1, Ljava/lang/String;

    iget-object v2, p0, Lcom/thermalzk/ThermalManager;->mVerifyBuf:[B

    const/4 v3, 0x0

    sget-object v4, Ljava/nio/charset/StandardCharsets;->UTF_8:Ljava/nio/charset/Charset;

    invoke-direct {v1, v2, v3, v0, v4}, Ljava/lang/String;-><init>([BIILjava/nio/charset/Charset;)V

    invoke-virtual {v1}, Ljava/lang/String;->trim()Ljava/lang/String;

    move-result-object v0

    :goto_42
    invoke-virtual {p1, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-nez v1, :cond_77

    const-string v1, "ThermalZK"

    new-instance v2, Ljava/lang/StringBuilder;

    invoke-direct {v2}, Ljava/lang/StringBuilder;-><init>()V

    const-string v3, "Fast I/O verify failed (wrote=\'"

    invoke-virtual {v2, v3}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    move-result-object v2

    invoke-virtual {v2, p1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    move-result-object v2

    const-string v3, "\', read=\'"

    invoke-virtual {v2, v3}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    move-result-object v2

    invoke-virtual {v2, v0}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    move-result-object v0

    const-string v2, "\'). Switching to Standard I/O."

    invoke-virtual {v0, v2}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    move-result-object v0

    invoke-virtual {v0}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;

    move-result-object v0

    invoke-static {v1, v0}, Landroid/util/Log;->w(Ljava/lang/String;Ljava/lang/String;)I

    invoke-direct {p0, p2}, Lcom/thermalzk/ThermalManager;->fallbackToStandard([B)V

    :cond_73
    :goto_73
    return-void

    :cond_74
    const-string v0, ""

    goto :goto_42

    :cond_77
    const-string v0, "ThermalZK"

    new-instance v1, Ljava/lang/StringBuilder;

    invoke-direct {v1}, Ljava/lang/StringBuilder;-><init>()V

    const-string v2, "Fast I/O verified OK (mode=\'"

    invoke-virtual {v1, v2}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    move-result-object v1

    invoke-virtual {v1, p1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    move-result-object v1

    const-string v2, "\'). Keeping Fast I/O."

    invoke-virtual {v1, v2}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    move-result-object v1

    invoke-virtual {v1}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;

    move-result-object v1

    invoke-static {v0, v1}, Landroid/util/Log;->i(Ljava/lang/String;Ljava/lang/String;)I
    :try_end_95
    .catch Ljava/io/IOException; {:try_start_1 .. :try_end_95} :catch_96

    goto :goto_73

    :catch_96
    move-exception v0

    const-string v1, "ThermalZK"

    const-string v2, "Fast I/O exception. Switching to Standard I/O."

    invoke-static {v1, v2, v0}, Landroid/util/Log;->w(Ljava/lang/String;Ljava/lang/String;Ljava/lang/Throwable;)I

    iget-boolean v0, p0, Lcom/thermalzk/ThermalManager;->mFastIOVerified:Z

    if-nez v0, :cond_a4

    iput-boolean v5, p0, Lcom/thermalzk/ThermalManager;->mFastIOVerified:Z

    :cond_a4
    invoke-direct {p0, p2}, Lcom/thermalzk/ThermalManager;->fallbackToStandard([B)V

    goto :goto_73
.end method

.method private doApplyHybrid(Ljava/lang/String;)V
    .registers 4

    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mByteCache:Ljava/util/HashMap;

    invoke-virtual {v0, p1}, Ljava/util/HashMap;->get(Ljava/lang/Object;)Ljava/lang/Object;

    move-result-object v0

    check-cast v0, [B

    if-nez v0, :cond_15

    sget-object v0, Ljava/nio/charset/StandardCharsets;->UTF_8:Ljava/nio/charset/Charset;

    invoke-virtual {p1, v0}, Ljava/lang/String;->getBytes(Ljava/nio/charset/Charset;)[B

    move-result-object v0

    iget-object v1, p0, Lcom/thermalzk/ThermalManager;->mByteCache:Ljava/util/HashMap;

    invoke-virtual {v1, p1, v0}, Ljava/util/HashMap;->put(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;

    :cond_15
    iget-boolean v1, p0, Lcom/thermalzk/ThermalManager;->mUseFastIO:Z

    if-eqz v1, :cond_1d

    invoke-direct {p0, p1, v0}, Lcom/thermalzk/ThermalManager;->doApplyFastIO(Ljava/lang/String;[B)V

    :goto_1c
    return-void

    :cond_1d
    invoke-direct {p0, v0}, Lcom/thermalzk/ThermalManager;->doApplyStandard([B)V

    goto :goto_1c
.end method

.method private doApplyStandard([B)V
    .registers 6

    const/4 v2, 0x0

    :try_start_1
    new-instance v1, Ljava/io/FileOutputStream;

    const-string v0, "/sys/class/thermal/thermal_message/sconfig"

    invoke-direct {v1, v0}, Ljava/io/FileOutputStream;-><init>(Ljava/lang/String;)V
    :try_end_8
    .catch Ljava/io/IOException; {:try_start_1 .. :try_end_8} :catch_14
    .catchall {:try_start_1 .. :try_end_8} :catchall_25

    :try_start_8
    invoke-virtual {v1, p1}, Ljava/io/FileOutputStream;->write([B)V

    invoke-virtual {v1}, Ljava/io/FileOutputStream;->flush()V
    :try_end_e
    .catch Ljava/io/IOException; {:try_start_8 .. :try_end_e} :catch_33
    .catchall {:try_start_8 .. :try_end_e} :catchall_31

    if-eqz v1, :cond_13

    :try_start_10
    invoke-virtual {v1}, Ljava/io/FileOutputStream;->close()V
    :try_end_13
    .catch Ljava/io/IOException; {:try_start_10 .. :try_end_13} :catch_2d

    :cond_13
    :goto_13
    return-void

    :catch_14
    move-exception v0

    move-object v1, v2

    :goto_16
    :try_start_16
    const-string v2, "ThermalZK"

    const-string v3, "Standard I/O write failed"

    invoke-static {v2, v3, v0}, Landroid/util/Log;->e(Ljava/lang/String;Ljava/lang/String;Ljava/lang/Throwable;)I
    :try_end_1d
    .catchall {:try_start_16 .. :try_end_1d} :catchall_31

    if-eqz v1, :cond_13

    :try_start_1f
    invoke-virtual {v1}, Ljava/io/FileOutputStream;->close()V
    :try_end_22
    .catch Ljava/io/IOException; {:try_start_1f .. :try_end_22} :catch_23

    goto :goto_13

    :catch_23
    move-exception v0

    goto :goto_13

    :catchall_25
    move-exception v0

    move-object v1, v2

    :goto_27
    if-eqz v1, :cond_2c

    :try_start_29
    invoke-virtual {v1}, Ljava/io/FileOutputStream;->close()V
    :try_end_2c
    .catch Ljava/io/IOException; {:try_start_29 .. :try_end_2c} :catch_2f

    :cond_2c
    :goto_2c
    throw v0

    :catch_2d
    move-exception v0

    goto :goto_13

    :catch_2f
    move-exception v1

    goto :goto_2c

    :catchall_31
    move-exception v0

    goto :goto_27

    :catch_33
    move-exception v0

    goto :goto_16
.end method

.method private doReload()V
    .registers 8

    const/4 v2, 0x0

    new-instance v1, Ljava/io/File;

    const-string v0, "/data/user_de/0/com.android.settings/shared_prefs/ThermalConfig.xml"

    invoke-direct {v1, v0}, Ljava/io/File;-><init>(Ljava/lang/String;)V

    invoke-virtual {v1}, Ljava/io/File;->exists()Z

    move-result v0

    if-nez v0, :cond_20

    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mModeMapRef:Ljava/util/concurrent/atomic/AtomicReference;

    new-instance v1, Landroid/util/ArrayMap;

    invoke-direct {v1}, Landroid/util/ArrayMap;-><init>()V

    invoke-virtual {v0, v1}, Ljava/util/concurrent/atomic/AtomicReference;->set(Ljava/lang/Object;)V

    const-string v0, "ThermalZK"

    const-string v1, "Config file not found, map cleared."

    invoke-static {v0, v1}, Landroid/util/Log;->w(Ljava/lang/String;Ljava/lang/String;)I

    :cond_1f
    :goto_1f
    return-void

    :cond_20
    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mModeMapRef:Ljava/util/concurrent/atomic/AtomicReference;

    invoke-virtual {v0}, Ljava/util/concurrent/atomic/AtomicReference;->get()Ljava/lang/Object;

    move-result-object v0

    check-cast v0, Landroid/util/ArrayMap;

    if-eqz v0, :cond_30

    invoke-virtual {v0}, Landroid/util/ArrayMap;->isEmpty()Z

    move-result v3

    if-eqz v3, :cond_ae

    :cond_30
    const/16 v0, 0x20

    :goto_32
    new-instance v4, Landroid/util/ArrayMap;

    invoke-direct {v4, v0}, Landroid/util/ArrayMap;-><init>(I)V

    :try_start_37
    new-instance v3, Ljava/io/FileInputStream;

    invoke-direct {v3, v1}, Ljava/io/FileInputStream;-><init>(Ljava/io/File;)V
    :try_end_3c
    .catch Ljava/lang/Exception; {:try_start_37 .. :try_end_3c} :catch_110
    .catchall {:try_start_37 .. :try_end_3c} :catchall_f8

    :try_start_3c
    new-instance v1, Ljava/io/BufferedInputStream;

    const/16 v0, 0x1000

    invoke-direct {v1, v3, v0}, Ljava/io/BufferedInputStream;-><init>(Ljava/io/InputStream;I)V
    :try_end_43
    .catch Ljava/lang/Exception; {:try_start_3c .. :try_end_43} :catch_114
    .catchall {:try_start_3c .. :try_end_43} :catchall_10b

    :try_start_43
    invoke-static {}, Landroid/util/Xml;->newPullParser()Lorg/xmlpull/v1/XmlPullParser;

    move-result-object v0

    sget-object v2, Ljava/nio/charset/StandardCharsets;->UTF_8:Ljava/nio/charset/Charset;

    invoke-virtual {v2}, Ljava/nio/charset/Charset;->name()Ljava/lang/String;

    move-result-object v2

    invoke-interface {v0, v1, v2}, Lorg/xmlpull/v1/XmlPullParser;->setInput(Ljava/io/InputStream;Ljava/lang/String;)V

    :cond_50
    :goto_50
    invoke-interface {v0}, Lorg/xmlpull/v1/XmlPullParser;->next()I

    move-result v2

    const/4 v5, 0x1

    if-eq v2, v5, :cond_b3

    const/4 v5, 0x2

    if-ne v2, v5, :cond_50

    const-string v2, "string"

    invoke-interface {v0}, Lorg/xmlpull/v1/XmlPullParser;->getName()Ljava/lang/String;

    move-result-object v5

    invoke-virtual {v2, v5}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v2

    if-eqz v2, :cond_50

    const/4 v2, 0x0

    const-string v5, "name"

    invoke-interface {v0, v2, v5}, Lorg/xmlpull/v1/XmlPullParser;->getAttributeValue(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;

    move-result-object v2

    if-eqz v2, :cond_50

    invoke-virtual {v2}, Ljava/lang/String;->isEmpty()Z

    move-result v5

    if-nez v5, :cond_50

    const-string v5, "show_system"

    invoke-virtual {v5, v2}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v5

    if-nez v5, :cond_50

    invoke-interface {v0}, Lorg/xmlpull/v1/XmlPullParser;->next()I

    move-result v5

    const/4 v6, 0x4

    if-ne v5, v6, :cond_50

    invoke-interface {v0}, Lorg/xmlpull/v1/XmlPullParser;->getText()Ljava/lang/String;

    move-result-object v5

    if-eqz v5, :cond_50

    invoke-virtual {v5}, Ljava/lang/String;->isEmpty()Z

    move-result v6

    if-nez v6, :cond_50

    invoke-virtual {v2}, Ljava/lang/String;->intern()Ljava/lang/String;

    move-result-object v2

    invoke-virtual {v5}, Ljava/lang/String;->intern()Ljava/lang/String;

    move-result-object v5

    invoke-virtual {v4, v2, v5}, Landroid/util/ArrayMap;->put(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;
    :try_end_9b
    .catch Ljava/lang/Exception; {:try_start_43 .. :try_end_9b} :catch_9c
    .catchall {:try_start_43 .. :try_end_9b} :catchall_10e

    goto :goto_50

    :catch_9c
    move-exception v0

    :goto_9d
    :try_start_9d
    const-string v2, "ThermalZK"

    const-string v4, "Failed to reload config"

    invoke-static {v2, v4, v0}, Landroid/util/Log;->e(Ljava/lang/String;Ljava/lang/String;Ljava/lang/Throwable;)I
    :try_end_a4
    .catchall {:try_start_9d .. :try_end_a4} :catchall_10e

    if-eqz v1, :cond_ee

    :try_start_a6
    invoke-virtual {v1}, Ljava/io/BufferedInputStream;->close()V
    :try_end_a9
    .catch Ljava/io/IOException; {:try_start_a6 .. :try_end_a9} :catch_ab

    goto/16 :goto_1f

    :catch_ab
    move-exception v0

    goto/16 :goto_1f

    :cond_ae
    invoke-virtual {v0}, Landroid/util/ArrayMap;->size()I

    move-result v0

    goto :goto_32

    :cond_b3
    :try_start_b3
    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mModeMapRef:Ljava/util/concurrent/atomic/AtomicReference;

    invoke-virtual {v0, v4}, Ljava/util/concurrent/atomic/AtomicReference;->set(Ljava/lang/Object;)V

    const-string v0, "ThermalZK"

    new-instance v2, Ljava/lang/StringBuilder;

    invoke-direct {v2}, Ljava/lang/StringBuilder;-><init>()V

    const-string v5, "Config reloaded: "

    invoke-virtual {v2, v5}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    move-result-object v2

    invoke-virtual {v4}, Landroid/util/ArrayMap;->size()I

    move-result v4

    invoke-virtual {v2, v4}, Ljava/lang/StringBuilder;->append(I)Ljava/lang/StringBuilder;

    move-result-object v2

    const-string v4, " entries."

    invoke-virtual {v2, v4}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    move-result-object v2

    invoke-virtual {v2}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;

    move-result-object v2

    invoke-static {v0, v2}, Landroid/util/Log;->i(Ljava/lang/String;Ljava/lang/String;)I
    :try_end_da
    .catch Ljava/lang/Exception; {:try_start_b3 .. :try_end_da} :catch_9c
    .catchall {:try_start_b3 .. :try_end_da} :catchall_10e

    if-eqz v1, :cond_e4

    :try_start_dc
    invoke-virtual {v1}, Ljava/io/BufferedInputStream;->close()V
    :try_end_df
    .catch Ljava/io/IOException; {:try_start_dc .. :try_end_df} :catch_e1

    goto/16 :goto_1f

    :catch_e1
    move-exception v0

    goto/16 :goto_1f

    :cond_e4
    if-eqz v3, :cond_1f

    :try_start_e6
    invoke-virtual {v3}, Ljava/io/FileInputStream;->close()V
    :try_end_e9
    .catch Ljava/io/IOException; {:try_start_e6 .. :try_end_e9} :catch_eb

    goto/16 :goto_1f

    :catch_eb
    move-exception v0

    goto/16 :goto_1f

    :cond_ee
    if-eqz v3, :cond_1f

    :try_start_f0
    invoke-virtual {v3}, Ljava/io/FileInputStream;->close()V
    :try_end_f3
    .catch Ljava/io/IOException; {:try_start_f0 .. :try_end_f3} :catch_f5

    goto/16 :goto_1f

    :catch_f5
    move-exception v0

    goto/16 :goto_1f

    :catchall_f8
    move-exception v0

    move-object v1, v2

    move-object v3, v2

    :goto_fb
    if-eqz v1, :cond_101

    :try_start_fd
    invoke-virtual {v1}, Ljava/io/BufferedInputStream;->close()V
    :try_end_100
    .catch Ljava/io/IOException; {:try_start_fd .. :try_end_100} :catch_109

    :cond_100
    :goto_100
    throw v0

    :cond_101
    if-eqz v3, :cond_100

    :try_start_103
    invoke-virtual {v3}, Ljava/io/FileInputStream;->close()V
    :try_end_106
    .catch Ljava/io/IOException; {:try_start_103 .. :try_end_106} :catch_107

    goto :goto_100

    :catch_107
    move-exception v1

    goto :goto_100

    :catch_109
    move-exception v1

    goto :goto_100

    :catchall_10b
    move-exception v0

    move-object v1, v2

    goto :goto_fb

    :catchall_10e
    move-exception v0

    goto :goto_fb

    :catch_110
    move-exception v0

    move-object v1, v2

    move-object v3, v2

    goto :goto_9d

    :catch_114
    move-exception v0

    move-object v1, v2

    goto :goto_9d
.end method

.method private fallbackToStandard([B)V
    .registers 3

    const/4 v0, 0x0

    iput-boolean v0, p0, Lcom/thermalzk/ThermalManager;->mUseFastIO:Z

    invoke-direct {p0}, Lcom/thermalzk/ThermalManager;->closeRaf()V

    invoke-direct {p0, p1}, Lcom/thermalzk/ThermalManager;->doApplyStandard([B)V

    return-void
.end method

.method public static getInstance()Lcom/thermalzk/ThermalManager;
    .registers 2

    sget-object v0, Lcom/thermalzk/ThermalManager;->sInstance:Lcom/thermalzk/ThermalManager;

    if-nez v0, :cond_13

    const-class v1, Lcom/thermalzk/ThermalManager;

    monitor-enter v1

    :try_start_7
    sget-object v0, Lcom/thermalzk/ThermalManager;->sInstance:Lcom/thermalzk/ThermalManager;

    if-nez v0, :cond_12

    new-instance v0, Lcom/thermalzk/ThermalManager;

    invoke-direct {v0}, Lcom/thermalzk/ThermalManager;-><init>()V

    sput-object v0, Lcom/thermalzk/ThermalManager;->sInstance:Lcom/thermalzk/ThermalManager;

    :cond_12
    monitor-exit v1
    :try_end_13
    .catchall {:try_start_7 .. :try_end_13} :catchall_16

    :cond_13
    sget-object v0, Lcom/thermalzk/ThermalManager;->sInstance:Lcom/thermalzk/ThermalManager;

    return-object v0

    :catchall_16
    move-exception v0

    :try_start_17
    monitor-exit v1
    :try_end_18
    .catchall {:try_start_17 .. :try_end_18} :catchall_16

    throw v0
.end method

.method private initFileObserver()V
    .registers 5

    new-instance v0, Ljava/io/File;

    const-string v1, "/data/user_de/0/com.android.settings/shared_prefs/ThermalConfig.xml"

    invoke-direct {v0, v1}, Ljava/io/File;-><init>(Ljava/lang/String;)V

    invoke-virtual {v0}, Ljava/io/File;->getParentFile()Ljava/io/File;

    move-result-object v1

    if-nez v1, :cond_15

    const-string v0, "ThermalZK"

    const-string v1, "Config parent directory is null, FileObserver not started."

    invoke-static {v0, v1}, Landroid/util/Log;->e(Ljava/lang/String;Ljava/lang/String;)I

    :goto_14
    return-void

    :cond_15
    invoke-virtual {v0}, Ljava/io/File;->getName()Ljava/lang/String;

    move-result-object v0

    new-instance v2, Lcom/thermalzk/ThermalManager$2;

    invoke-virtual {v1}, Ljava/io/File;->getAbsolutePath()Ljava/lang/String;

    move-result-object v1

    const/16 v3, 0x8

    invoke-direct {v2, p0, v1, v3, v0}, Lcom/thermalzk/ThermalManager$2;-><init>(Lcom/thermalzk/ThermalManager;Ljava/lang/String;ILjava/lang/String;)V

    iput-object v2, p0, Lcom/thermalzk/ThermalManager;->mObserver:Landroid/os/FileObserver;

    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mObserver:Landroid/os/FileObserver;

    invoke-virtual {v0}, Landroid/os/FileObserver;->startWatching()V

    goto :goto_14
.end method


# virtual methods
.method public onActivityResumed(Ljava/lang/String;)V
    .registers 6

    const/4 v3, 0x2

    if-eqz p1, :cond_9

    invoke-virtual {p1}, Ljava/lang/String;->isEmpty()Z

    move-result v0

    if-eqz v0, :cond_a

    :cond_9
    :goto_9
    return-void

    :cond_a
    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mModeMapRef:Ljava/util/concurrent/atomic/AtomicReference;

    invoke-virtual {v0}, Ljava/util/concurrent/atomic/AtomicReference;->get()Ljava/lang/Object;

    move-result-object v0

    check-cast v0, Landroid/util/ArrayMap;

    if-eqz v0, :cond_9

    invoke-virtual {v0, p1}, Landroid/util/ArrayMap;->get(Ljava/lang/Object;)Ljava/lang/Object;

    move-result-object v0

    check-cast v0, Ljava/lang/String;

    if-eqz v0, :cond_22

    invoke-virtual {v0}, Ljava/lang/String;->isEmpty()Z

    move-result v1

    if-eqz v1, :cond_24

    :cond_22
    const-string v0, "0"

    :cond_24
    iget-object v1, p0, Lcom/thermalzk/ThermalManager;->mHandler:Landroid/os/Handler;

    invoke-virtual {v1, v3}, Landroid/os/Handler;->removeMessages(I)V

    iget-object v1, p0, Lcom/thermalzk/ThermalManager;->mHandler:Landroid/os/Handler;

    const/4 v2, 0x3

    invoke-virtual {v1, v2}, Landroid/os/Handler;->removeMessages(I)V

    iget-object v1, p0, Lcom/thermalzk/ThermalManager;->mHandler:Landroid/os/Handler;

    iget-object v2, p0, Lcom/thermalzk/ThermalManager;->mHandler:Landroid/os/Handler;

    invoke-virtual {v2, v3, v0}, Landroid/os/Handler;->obtainMessage(ILjava/lang/Object;)Landroid/os/Message;

    move-result-object v0

    const-wide/16 v2, 0x3e8

    invoke-virtual {v1, v0, v2, v3}, Landroid/os/Handler;->sendMessageDelayed(Landroid/os/Message;J)Z

    goto :goto_9
.end method

.method public onScreenOff()V
    .registers 5

    const/4 v3, 0x3

    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mHandler:Landroid/os/Handler;

    const/4 v1, 0x2

    invoke-virtual {v0, v1}, Landroid/os/Handler;->removeMessages(I)V

    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mHandler:Landroid/os/Handler;

    invoke-virtual {v0, v3}, Landroid/os/Handler;->removeMessages(I)V

    iget-object v0, p0, Lcom/thermalzk/ThermalManager;->mHandler:Landroid/os/Handler;

    iget-object v1, p0, Lcom/thermalzk/ThermalManager;->mHandler:Landroid/os/Handler;

    const-string v2, "0"

    invoke-virtual {v1, v3, v2}, Landroid/os/Handler;->obtainMessage(ILjava/lang/Object;)Landroid/os/Message;

    move-result-object v1

    invoke-virtual {v0, v1}, Landroid/os/Handler;->sendMessage(Landroid/os/Message;)Z

    return-void
.end method
