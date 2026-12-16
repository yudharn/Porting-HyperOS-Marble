.class final Lcom/thermalzk/ThermalProfiles$IconLoadTask;
.super Ljava/lang/Object;

# interfaces
.implements Ljava/lang/Runnable;


# annotations
.annotation system Ldalvik/annotation/EnclosingClass;
    value = Lcom/thermalzk/ThermalProfiles;
.end annotation

.annotation system Ldalvik/annotation/InnerClass;
    accessFlags = 0x1a
    name = "IconLoadTask"
.end annotation


# instance fields
.field private final mPkg:Ljava/lang/String;

.field private final mRef:Ljava/lang/ref/WeakReference;
    .annotation system Ldalvik/annotation/Signature;
        value = {
            "Ljava/lang/ref/WeakReference",
            "<",
            "Lcom/thermalzk/ThermalProfiles;",
            ">;"
        }
    .end annotation
.end field

.field private final mVh:Lcom/thermalzk/ThermalProfiles$ViewHolder;


# direct methods
.method constructor <init>(Lcom/thermalzk/ThermalProfiles;Lcom/thermalzk/ThermalProfiles$ViewHolder;Ljava/lang/String;)V
    .registers 5

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    new-instance v0, Ljava/lang/ref/WeakReference;

    invoke-direct {v0, p1}, Ljava/lang/ref/WeakReference;-><init>(Ljava/lang/Object;)V

    iput-object v0, p0, Lcom/thermalzk/ThermalProfiles$IconLoadTask;->mRef:Ljava/lang/ref/WeakReference;

    iput-object p2, p0, Lcom/thermalzk/ThermalProfiles$IconLoadTask;->mVh:Lcom/thermalzk/ThermalProfiles$ViewHolder;

    iput-object p3, p0, Lcom/thermalzk/ThermalProfiles$IconLoadTask;->mPkg:Ljava/lang/String;

    return-void
.end method


# virtual methods
.method public run()V
    .registers 7

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$IconLoadTask;->mRef:Ljava/lang/ref/WeakReference;

    invoke-virtual {v0}, Ljava/lang/ref/WeakReference;->get()Ljava/lang/Object;

    move-result-object v0

    check-cast v0, Lcom/thermalzk/ThermalProfiles;

    if-eqz v0, :cond_10

    invoke-virtual {v0}, Lcom/thermalzk/ThermalProfiles;->isDestroyed()Z

    move-result v1

    if-eqz v1, :cond_11

    :cond_10
    :goto_10
    return-void

    :cond_11
    :try_start_11
    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$400(Lcom/thermalzk/ThermalProfiles;)Landroid/content/pm/PackageManager;

    move-result-object v1

    iget-object v2, p0, Lcom/thermalzk/ThermalProfiles$IconLoadTask;->mPkg:Ljava/lang/String;

    invoke-virtual {v1, v2}, Landroid/content/pm/PackageManager;->getApplicationIcon(Ljava/lang/String;)Landroid/graphics/drawable/Drawable;
    :try_end_1a
    .catch Ljava/lang/Exception; {:try_start_11 .. :try_end_1a} :catch_35

    move-result-object v1

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$2200(Lcom/thermalzk/ThermalProfiles;)Landroid/util/LruCache;

    move-result-object v2

    iget-object v3, p0, Lcom/thermalzk/ThermalProfiles$IconLoadTask;->mPkg:Ljava/lang/String;

    invoke-virtual {v2, v3, v1}, Landroid/util/LruCache;->put(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$900(Lcom/thermalzk/ThermalProfiles;)Landroid/os/Handler;

    move-result-object v2

    new-instance v3, Lcom/thermalzk/ThermalProfiles$IconPublishTask;

    iget-object v4, p0, Lcom/thermalzk/ThermalProfiles$IconLoadTask;->mVh:Lcom/thermalzk/ThermalProfiles$ViewHolder;

    iget-object v5, p0, Lcom/thermalzk/ThermalProfiles$IconLoadTask;->mPkg:Ljava/lang/String;

    invoke-direct {v3, v0, v4, v5, v1}, Lcom/thermalzk/ThermalProfiles$IconPublishTask;-><init>(Lcom/thermalzk/ThermalProfiles;Lcom/thermalzk/ThermalProfiles$ViewHolder;Ljava/lang/String;Landroid/graphics/drawable/Drawable;)V

    invoke-virtual {v2, v3}, Landroid/os/Handler;->post(Ljava/lang/Runnable;)Z

    goto :goto_10

    :catch_35
    move-exception v0

    goto :goto_10
.end method
