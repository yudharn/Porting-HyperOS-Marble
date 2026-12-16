.class final Lcom/thermalzk/ThermalProfiles$PublishTask;
.super Ljava/lang/Object;

# interfaces
.implements Ljava/lang/Runnable;


# annotations
.annotation system Ldalvik/annotation/EnclosingClass;
    value = Lcom/thermalzk/ThermalProfiles;
.end annotation

.annotation system Ldalvik/annotation/InnerClass;
    accessFlags = 0x12
    name = "PublishTask"
.end annotation


# instance fields
.field private final mGen:I

.field private final mResult:Ljava/util/List;
    .annotation system Ldalvik/annotation/Signature;
        value = {
            "Ljava/util/List",
            "<",
            "Lcom/thermalzk/ThermalProfiles$AppItem;",
            ">;"
        }
    .end annotation
.end field

.field final synthetic this$0:Lcom/thermalzk/ThermalProfiles;


# direct methods
.method constructor <init>(Lcom/thermalzk/ThermalProfiles;ILjava/util/List;)V
    .registers 4
    .annotation system Ldalvik/annotation/Signature;
        value = {
            "(I",
            "Ljava/util/List",
            "<",
            "Lcom/thermalzk/ThermalProfiles$AppItem;",
            ">;)V"
        }
    .end annotation

    iput-object p1, p0, Lcom/thermalzk/ThermalProfiles$PublishTask;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    iput p2, p0, Lcom/thermalzk/ThermalProfiles$PublishTask;->mGen:I

    iput-object p3, p0, Lcom/thermalzk/ThermalProfiles$PublishTask;->mResult:Ljava/util/List;

    return-void
.end method


# virtual methods
.method public run()V
    .registers 3

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$PublishTask;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-virtual {v0}, Lcom/thermalzk/ThermalProfiles;->isDestroyed()Z

    move-result v0

    if-nez v0, :cond_12

    iget v0, p0, Lcom/thermalzk/ThermalProfiles$PublishTask;->mGen:I

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles$PublishTask;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v1}, Lcom/thermalzk/ThermalProfiles;->access$1000(Lcom/thermalzk/ThermalProfiles;)I

    move-result v1

    if-eq v0, v1, :cond_13

    :cond_12
    :goto_12
    return-void

    :cond_13
    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$PublishTask;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$1100(Lcom/thermalzk/ThermalProfiles;)Ljava/util/List;

    move-result-object v0

    invoke-interface {v0}, Ljava/util/List;->clear()V

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$PublishTask;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$1100(Lcom/thermalzk/ThermalProfiles;)Ljava/util/List;

    move-result-object v0

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles$PublishTask;->mResult:Ljava/util/List;

    invoke-interface {v0, v1}, Ljava/util/List;->addAll(Ljava/util/Collection;)Z

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$PublishTask;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$1200(Lcom/thermalzk/ThermalProfiles;)Landroid/widget/ProgressBar;

    move-result-object v0

    const/16 v1, 0x8

    invoke-virtual {v0, v1}, Landroid/widget/ProgressBar;->setVisibility(I)V

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$PublishTask;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$000(Lcom/thermalzk/ThermalProfiles;)V

    goto :goto_12
.end method
