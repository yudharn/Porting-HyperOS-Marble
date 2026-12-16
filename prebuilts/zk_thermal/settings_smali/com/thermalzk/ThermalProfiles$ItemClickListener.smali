.class final Lcom/thermalzk/ThermalProfiles$ItemClickListener;
.super Ljava/lang/Object;

# interfaces
.implements Landroid/widget/AdapterView$OnItemClickListener;


# annotations
.annotation system Ldalvik/annotation/EnclosingClass;
    value = Lcom/thermalzk/ThermalProfiles;
.end annotation

.annotation system Ldalvik/annotation/InnerClass;
    accessFlags = 0x12
    name = "ItemClickListener"
.end annotation


# instance fields
.field final synthetic this$0:Lcom/thermalzk/ThermalProfiles;


# direct methods
.method private constructor <init>(Lcom/thermalzk/ThermalProfiles;)V
    .registers 2

    iput-object p1, p0, Lcom/thermalzk/ThermalProfiles$ItemClickListener;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    return-void
.end method

.method synthetic constructor <init>(Lcom/thermalzk/ThermalProfiles;Lcom/thermalzk/ThermalProfiles$1;)V
    .registers 3

    invoke-direct {p0, p1}, Lcom/thermalzk/ThermalProfiles$ItemClickListener;-><init>(Lcom/thermalzk/ThermalProfiles;)V

    return-void
.end method


# virtual methods
.method public onItemClick(Landroid/widget/AdapterView;Landroid/view/View;IJ)V
    .registers 8
    .annotation system Ldalvik/annotation/Signature;
        value = {
            "(",
            "Landroid/widget/AdapterView",
            "<*>;",
            "Landroid/view/View;",
            "IJ)V"
        }
    .end annotation

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$ItemClickListener;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$1500(Lcom/thermalzk/ThermalProfiles;)Ljava/util/List;

    move-result-object v0

    invoke-interface {v0}, Ljava/util/List;->size()I

    move-result v0

    if-ge p3, v0, :cond_1d

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles$ItemClickListener;->this$0:Lcom/thermalzk/ThermalProfiles;

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$ItemClickListener;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$1500(Lcom/thermalzk/ThermalProfiles;)Ljava/util/List;

    move-result-object v0

    invoke-interface {v0, p3}, Ljava/util/List;->get(I)Ljava/lang/Object;

    move-result-object v0

    check-cast v0, Lcom/thermalzk/ThermalProfiles$AppItem;

    invoke-static {v1, v0}, Lcom/thermalzk/ThermalProfiles;->access$2600(Lcom/thermalzk/ThermalProfiles;Lcom/thermalzk/ThermalProfiles$AppItem;)V

    :cond_1d
    return-void
.end method
