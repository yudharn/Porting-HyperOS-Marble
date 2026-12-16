.class final Lcom/thermalzk/ThermalProfiles$QueryListener;
.super Ljava/lang/Object;

# interfaces
.implements Landroid/widget/SearchView$OnQueryTextListener;


# annotations
.annotation system Ldalvik/annotation/EnclosingClass;
    value = Lcom/thermalzk/ThermalProfiles;
.end annotation

.annotation system Ldalvik/annotation/InnerClass;
    accessFlags = 0x12
    name = "QueryListener"
.end annotation


# instance fields
.field final synthetic this$0:Lcom/thermalzk/ThermalProfiles;


# direct methods
.method private constructor <init>(Lcom/thermalzk/ThermalProfiles;)V
    .registers 2

    iput-object p1, p0, Lcom/thermalzk/ThermalProfiles$QueryListener;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    return-void
.end method

.method synthetic constructor <init>(Lcom/thermalzk/ThermalProfiles;Lcom/thermalzk/ThermalProfiles$1;)V
    .registers 3

    invoke-direct {p0, p1}, Lcom/thermalzk/ThermalProfiles$QueryListener;-><init>(Lcom/thermalzk/ThermalProfiles;)V

    return-void
.end method


# virtual methods
.method public onQueryTextChange(Ljava/lang/String;)Z
    .registers 6

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles$QueryListener;->this$0:Lcom/thermalzk/ThermalProfiles;

    if-eqz p1, :cond_2d

    invoke-virtual {p1}, Ljava/lang/String;->toLowerCase()Ljava/lang/String;

    move-result-object v0

    :goto_8
    invoke-static {v1, v0}, Lcom/thermalzk/ThermalProfiles;->access$2402(Lcom/thermalzk/ThermalProfiles;Ljava/lang/String;)Ljava/lang/String;

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$QueryListener;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$900(Lcom/thermalzk/ThermalProfiles;)Landroid/os/Handler;

    move-result-object v0

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles$QueryListener;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v1}, Lcom/thermalzk/ThermalProfiles;->access$2500(Lcom/thermalzk/ThermalProfiles;)Ljava/lang/Runnable;

    move-result-object v1

    invoke-virtual {v0, v1}, Landroid/os/Handler;->removeCallbacks(Ljava/lang/Runnable;)V

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$QueryListener;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$900(Lcom/thermalzk/ThermalProfiles;)Landroid/os/Handler;

    move-result-object v0

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles$QueryListener;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v1}, Lcom/thermalzk/ThermalProfiles;->access$2500(Lcom/thermalzk/ThermalProfiles;)Ljava/lang/Runnable;

    move-result-object v1

    const-wide/16 v2, 0x96

    invoke-virtual {v0, v1, v2, v3}, Landroid/os/Handler;->postDelayed(Ljava/lang/Runnable;J)Z

    const/4 v0, 0x1

    return v0

    :cond_2d
    const-string v0, ""

    goto :goto_8
.end method

.method public onQueryTextSubmit(Ljava/lang/String;)Z
    .registers 3

    const/4 v0, 0x0

    return v0
.end method
