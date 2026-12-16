.class final Lcom/thermalzk/ThermalProfiles$IconPublishTask;
.super Ljava/lang/Object;

# interfaces
.implements Ljava/lang/Runnable;


# annotations
.annotation system Ldalvik/annotation/EnclosingClass;
    value = Lcom/thermalzk/ThermalProfiles;
.end annotation

.annotation system Ldalvik/annotation/InnerClass;
    accessFlags = 0x1a
    name = "IconPublishTask"
.end annotation


# instance fields
.field private final mIcon:Landroid/graphics/drawable/Drawable;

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
.method constructor <init>(Lcom/thermalzk/ThermalProfiles;Lcom/thermalzk/ThermalProfiles$ViewHolder;Ljava/lang/String;Landroid/graphics/drawable/Drawable;)V
    .registers 6

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    new-instance v0, Ljava/lang/ref/WeakReference;

    invoke-direct {v0, p1}, Ljava/lang/ref/WeakReference;-><init>(Ljava/lang/Object;)V

    iput-object v0, p0, Lcom/thermalzk/ThermalProfiles$IconPublishTask;->mRef:Ljava/lang/ref/WeakReference;

    iput-object p2, p0, Lcom/thermalzk/ThermalProfiles$IconPublishTask;->mVh:Lcom/thermalzk/ThermalProfiles$ViewHolder;

    iput-object p3, p0, Lcom/thermalzk/ThermalProfiles$IconPublishTask;->mPkg:Ljava/lang/String;

    iput-object p4, p0, Lcom/thermalzk/ThermalProfiles$IconPublishTask;->mIcon:Landroid/graphics/drawable/Drawable;

    return-void
.end method


# virtual methods
.method public run()V
    .registers 3

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$IconPublishTask;->mRef:Ljava/lang/ref/WeakReference;

    invoke-virtual {v0}, Ljava/lang/ref/WeakReference;->get()Ljava/lang/Object;

    move-result-object v0

    check-cast v0, Lcom/thermalzk/ThermalProfiles;

    if-eqz v0, :cond_10

    invoke-virtual {v0}, Lcom/thermalzk/ThermalProfiles;->isDestroyed()Z

    move-result v0

    if-eqz v0, :cond_11

    :cond_10
    :goto_10
    return-void

    :cond_11
    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$IconPublishTask;->mPkg:Ljava/lang/String;

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles$IconPublishTask;->mVh:Lcom/thermalzk/ThermalProfiles$ViewHolder;

    iget-object v1, v1, Lcom/thermalzk/ThermalProfiles$ViewHolder;->boundPkg:Ljava/lang/String;

    invoke-virtual {v0, v1}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v0

    if-eqz v0, :cond_10

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$IconPublishTask;->mVh:Lcom/thermalzk/ThermalProfiles$ViewHolder;

    iget-object v0, v0, Lcom/thermalzk/ThermalProfiles$ViewHolder;->icon:Landroid/widget/ImageView;

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles$IconPublishTask;->mIcon:Landroid/graphics/drawable/Drawable;

    invoke-virtual {v0, v1}, Landroid/widget/ImageView;->setImageDrawable(Landroid/graphics/drawable/Drawable;)V

    goto :goto_10
.end method
