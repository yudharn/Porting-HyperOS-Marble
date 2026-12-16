.class Lcom/thermalzk/ThermalProfiles$2;
.super Ljava/lang/Object;

# interfaces
.implements Ljava/lang/Runnable;


# annotations
.annotation system Ldalvik/annotation/EnclosingClass;
    value = Lcom/thermalzk/ThermalProfiles;
.end annotation

.annotation system Ldalvik/annotation/InnerClass;
    accessFlags = 0x0
    name = null
.end annotation


# instance fields
.field final synthetic this$0:Lcom/thermalzk/ThermalProfiles;


# direct methods
.method constructor <init>(Lcom/thermalzk/ThermalProfiles;)V
    .registers 2

    iput-object p1, p0, Lcom/thermalzk/ThermalProfiles$2;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    return-void
.end method


# virtual methods
.method public run()V
    .registers 2

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$2;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$000(Lcom/thermalzk/ThermalProfiles;)V

    return-void
.end method
