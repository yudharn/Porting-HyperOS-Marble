.class final Lcom/thermalzk/ThermalProfiles$ProfileClickListener;
.super Ljava/lang/Object;

# interfaces
.implements Landroid/content/DialogInterface$OnClickListener;


# annotations
.annotation system Ldalvik/annotation/EnclosingClass;
    value = Lcom/thermalzk/ThermalProfiles;
.end annotation

.annotation system Ldalvik/annotation/InnerClass;
    accessFlags = 0x12
    name = "ProfileClickListener"
.end annotation


# instance fields
.field private final mItem:Lcom/thermalzk/ThermalProfiles$AppItem;

.field final synthetic this$0:Lcom/thermalzk/ThermalProfiles;


# direct methods
.method constructor <init>(Lcom/thermalzk/ThermalProfiles;Lcom/thermalzk/ThermalProfiles$AppItem;)V
    .registers 3

    iput-object p1, p0, Lcom/thermalzk/ThermalProfiles$ProfileClickListener;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    iput-object p2, p0, Lcom/thermalzk/ThermalProfiles$ProfileClickListener;->mItem:Lcom/thermalzk/ThermalProfiles$AppItem;

    return-void
.end method


# virtual methods
.method public onClick(Landroid/content/DialogInterface;I)V
    .registers 6

    invoke-static {}, Lcom/thermalzk/ThermalProfiles;->access$1300()[Ljava/lang/String;

    move-result-object v0

    aget-object v0, v0, p2

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles$ProfileClickListener;->mItem:Lcom/thermalzk/ThermalProfiles$AppItem;

    iput-object v0, v1, Lcom/thermalzk/ThermalProfiles$AppItem;->mode:Ljava/lang/String;

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles$ProfileClickListener;->this$0:Lcom/thermalzk/ThermalProfiles;

    iget-object v2, p0, Lcom/thermalzk/ThermalProfiles$ProfileClickListener;->mItem:Lcom/thermalzk/ThermalProfiles$AppItem;

    invoke-static {v1, v2}, Lcom/thermalzk/ThermalProfiles;->access$700(Lcom/thermalzk/ThermalProfiles;Lcom/thermalzk/ThermalProfiles$AppItem;)V

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles$ProfileClickListener;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v1}, Lcom/thermalzk/ThermalProfiles;->access$500(Lcom/thermalzk/ThermalProfiles;)Landroid/content/SharedPreferences;

    move-result-object v1

    invoke-interface {v1}, Landroid/content/SharedPreferences;->edit()Landroid/content/SharedPreferences$Editor;

    move-result-object v1

    const-string v2, "0"

    invoke-virtual {v2, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v2

    if-eqz v2, :cond_37

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$ProfileClickListener;->mItem:Lcom/thermalzk/ThermalProfiles$AppItem;

    iget-object v0, v0, Lcom/thermalzk/ThermalProfiles$AppItem;->pkg:Ljava/lang/String;

    invoke-interface {v1, v0}, Landroid/content/SharedPreferences$Editor;->remove(Ljava/lang/String;)Landroid/content/SharedPreferences$Editor;

    :goto_2a
    invoke-interface {v1}, Landroid/content/SharedPreferences$Editor;->apply()V

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$ProfileClickListener;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$1400(Lcom/thermalzk/ThermalProfiles;)Lcom/thermalzk/ThermalProfiles$AppAdapter;

    move-result-object v0

    invoke-virtual {v0}, Lcom/thermalzk/ThermalProfiles$AppAdapter;->notifyDataSetChanged()V

    return-void

    :cond_37
    iget-object v2, p0, Lcom/thermalzk/ThermalProfiles$ProfileClickListener;->mItem:Lcom/thermalzk/ThermalProfiles$AppItem;

    iget-object v2, v2, Lcom/thermalzk/ThermalProfiles$AppItem;->pkg:Ljava/lang/String;

    invoke-interface {v1, v2, v0}, Landroid/content/SharedPreferences$Editor;->putString(Ljava/lang/String;Ljava/lang/String;)Landroid/content/SharedPreferences$Editor;

    goto :goto_2a
.end method
