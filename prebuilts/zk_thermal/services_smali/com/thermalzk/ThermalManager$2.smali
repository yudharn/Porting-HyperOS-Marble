.class Lcom/thermalzk/ThermalManager$2;
.super Landroid/os/FileObserver;


# annotations
.annotation system Ldalvik/annotation/EnclosingMethod;
    value = Lcom/thermalzk/ThermalManager;->initFileObserver()V
.end annotation

.annotation system Ldalvik/annotation/InnerClass;
    accessFlags = 0x0
    name = null
.end annotation


# instance fields
.field final synthetic this$0:Lcom/thermalzk/ThermalManager;

.field final synthetic val$targetName:Ljava/lang/String;


# direct methods
.method constructor <init>(Lcom/thermalzk/ThermalManager;Ljava/lang/String;ILjava/lang/String;)V
    .registers 5

    iput-object p1, p0, Lcom/thermalzk/ThermalManager$2;->this$0:Lcom/thermalzk/ThermalManager;

    iput-object p4, p0, Lcom/thermalzk/ThermalManager$2;->val$targetName:Ljava/lang/String;

    invoke-direct {p0, p2, p3}, Landroid/os/FileObserver;-><init>(Ljava/lang/String;I)V

    return-void
.end method


# virtual methods
.method public onEvent(ILjava/lang/String;)V
    .registers 7

    const/4 v1, 0x1

    iget-object v0, p0, Lcom/thermalzk/ThermalManager$2;->val$targetName:Ljava/lang/String;

    invoke-virtual {v0, p2}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v0

    if-eqz v0, :cond_1d

    iget-object v0, p0, Lcom/thermalzk/ThermalManager$2;->this$0:Lcom/thermalzk/ThermalManager;

    invoke-static {v0}, Lcom/thermalzk/ThermalManager;->access$200(Lcom/thermalzk/ThermalManager;)Landroid/os/Handler;

    move-result-object v0

    invoke-virtual {v0, v1}, Landroid/os/Handler;->removeMessages(I)V

    iget-object v0, p0, Lcom/thermalzk/ThermalManager$2;->this$0:Lcom/thermalzk/ThermalManager;

    invoke-static {v0}, Lcom/thermalzk/ThermalManager;->access$200(Lcom/thermalzk/ThermalManager;)Landroid/os/Handler;

    move-result-object v0

    const-wide/16 v2, 0x96

    invoke-virtual {v0, v1, v2, v3}, Landroid/os/Handler;->sendEmptyMessageDelayed(IJ)Z

    :cond_1d
    return-void
.end method
