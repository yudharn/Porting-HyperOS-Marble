.class Lcom/thermalzk/ThermalManager$1;
.super Landroid/os/Handler;


# annotations
.annotation system Ldalvik/annotation/EnclosingMethod;
    value = Lcom/thermalzk/ThermalManager;-><init>()V
.end annotation

.annotation system Ldalvik/annotation/InnerClass;
    accessFlags = 0x0
    name = null
.end annotation


# instance fields
.field final synthetic this$0:Lcom/thermalzk/ThermalManager;


# direct methods
.method constructor <init>(Lcom/thermalzk/ThermalManager;Landroid/os/Looper;)V
    .registers 3

    iput-object p1, p0, Lcom/thermalzk/ThermalManager$1;->this$0:Lcom/thermalzk/ThermalManager;

    invoke-direct {p0, p2}, Landroid/os/Handler;-><init>(Landroid/os/Looper;)V

    return-void
.end method


# virtual methods
.method public handleMessage(Landroid/os/Message;)V
    .registers 6

    iget v0, p1, Landroid/os/Message;->what:I

    packed-switch v0, :pswitch_data_2a

    :goto_5
    return-void

    :pswitch_6  #0x1
    iget-object v0, p0, Lcom/thermalzk/ThermalManager$1;->this$0:Lcom/thermalzk/ThermalManager;

    invoke-static {v0}, Lcom/thermalzk/ThermalManager;->access$000(Lcom/thermalzk/ThermalManager;)V

    goto :goto_5

    :pswitch_c  #0x2
    iget-object v0, p1, Landroid/os/Message;->obj:Ljava/lang/Object;

    check-cast v0, Ljava/lang/String;

    iget-object v1, p0, Lcom/thermalzk/ThermalManager$1;->this$0:Lcom/thermalzk/ThermalManager;

    invoke-static {v1, v0}, Lcom/thermalzk/ThermalManager;->access$100(Lcom/thermalzk/ThermalManager;Ljava/lang/String;)V

    const/4 v1, 0x2

    invoke-virtual {p0, v1, v0}, Lcom/thermalzk/ThermalManager$1;->obtainMessage(ILjava/lang/Object;)Landroid/os/Message;

    move-result-object v0

    const-wide/16 v2, 0x7d0

    invoke-virtual {p0, v0, v2, v3}, Lcom/thermalzk/ThermalManager$1;->sendMessageDelayed(Landroid/os/Message;J)Z

    goto :goto_5

    :pswitch_20  #0x3
    iget-object v0, p1, Landroid/os/Message;->obj:Ljava/lang/Object;

    check-cast v0, Ljava/lang/String;

    iget-object v1, p0, Lcom/thermalzk/ThermalManager$1;->this$0:Lcom/thermalzk/ThermalManager;

    invoke-static {v1, v0}, Lcom/thermalzk/ThermalManager;->access$100(Lcom/thermalzk/ThermalManager;Ljava/lang/String;)V

    goto :goto_5

    :pswitch_data_2a
    .packed-switch 0x1
        :pswitch_6  #00000001
        :pswitch_c  #00000002
        :pswitch_20  #00000003
    .end packed-switch
.end method
