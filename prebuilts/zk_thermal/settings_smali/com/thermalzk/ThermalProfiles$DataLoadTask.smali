.class final Lcom/thermalzk/ThermalProfiles$DataLoadTask;
.super Ljava/lang/Object;

# interfaces
.implements Ljava/lang/Runnable;


# annotations
.annotation system Ldalvik/annotation/EnclosingClass;
    value = Lcom/thermalzk/ThermalProfiles;
.end annotation

.annotation system Ldalvik/annotation/InnerClass;
    accessFlags = 0x12
    name = "DataLoadTask"
.end annotation


# instance fields
.field private final mGen:I

.field final synthetic this$0:Lcom/thermalzk/ThermalProfiles;


# direct methods
.method constructor <init>(Lcom/thermalzk/ThermalProfiles;I)V
    .registers 3

    iput-object p1, p0, Lcom/thermalzk/ThermalProfiles$DataLoadTask;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    iput p2, p0, Lcom/thermalzk/ThermalProfiles$DataLoadTask;->mGen:I

    return-void
.end method


# virtual methods
.method public run()V
    .registers 9

    const/4 v2, 0x0

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$DataLoadTask;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$400(Lcom/thermalzk/ThermalProfiles;)Landroid/content/pm/PackageManager;

    move-result-object v0

    invoke-virtual {v0, v2}, Landroid/content/pm/PackageManager;->getInstalledApplications(I)Ljava/util/List;

    move-result-object v4

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$DataLoadTask;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$500(Lcom/thermalzk/ThermalProfiles;)Landroid/content/SharedPreferences;

    move-result-object v0

    invoke-interface {v0}, Landroid/content/SharedPreferences;->getAll()Ljava/util/Map;

    move-result-object v5

    new-instance v6, Ljava/util/ArrayList;

    invoke-interface {v4}, Ljava/util/List;->size()I

    move-result v0

    invoke-direct {v6, v0}, Ljava/util/ArrayList;-><init>(I)V

    move v1, v2

    :goto_1f
    invoke-interface {v4}, Ljava/util/List;->size()I

    move-result v0

    if-ge v1, v0, :cond_82

    invoke-interface {v4, v1}, Ljava/util/List;->get(I)Ljava/lang/Object;

    move-result-object v0

    check-cast v0, Landroid/content/pm/ApplicationInfo;

    iget v3, v0, Landroid/content/pm/ApplicationInfo;->flags:I

    and-int/lit8 v3, v3, 0x1

    if-eqz v3, :cond_40

    const/4 v3, 0x1

    :goto_32
    iget-object v7, p0, Lcom/thermalzk/ThermalProfiles$DataLoadTask;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v7}, Lcom/thermalzk/ThermalProfiles;->access$600(Lcom/thermalzk/ThermalProfiles;)Z

    move-result v7

    if-nez v7, :cond_42

    if-eqz v3, :cond_42

    :goto_3c
    add-int/lit8 v0, v1, 0x1

    move v1, v0

    goto :goto_1f

    :cond_40
    move v3, v2

    goto :goto_32

    :cond_42
    new-instance v3, Lcom/thermalzk/ThermalProfiles$AppItem;

    invoke-direct {v3}, Lcom/thermalzk/ThermalProfiles$AppItem;-><init>()V

    iget-object v7, v0, Landroid/content/pm/ApplicationInfo;->packageName:Ljava/lang/String;

    iput-object v7, v3, Lcom/thermalzk/ThermalProfiles$AppItem;->pkg:Ljava/lang/String;

    iget-object v7, p0, Lcom/thermalzk/ThermalProfiles$DataLoadTask;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v7}, Lcom/thermalzk/ThermalProfiles;->access$400(Lcom/thermalzk/ThermalProfiles;)Landroid/content/pm/PackageManager;

    move-result-object v7

    invoke-virtual {v0, v7}, Landroid/content/pm/ApplicationInfo;->loadLabel(Landroid/content/pm/PackageManager;)Ljava/lang/CharSequence;

    move-result-object v0

    if-eqz v0, :cond_7c

    invoke-interface {v0}, Ljava/lang/CharSequence;->toString()Ljava/lang/String;

    move-result-object v0

    :goto_5b
    iput-object v0, v3, Lcom/thermalzk/ThermalProfiles$AppItem;->label:Ljava/lang/String;

    iget-object v0, v3, Lcom/thermalzk/ThermalProfiles$AppItem;->label:Ljava/lang/String;

    invoke-virtual {v0}, Ljava/lang/String;->toLowerCase()Ljava/lang/String;

    move-result-object v0

    iput-object v0, v3, Lcom/thermalzk/ThermalProfiles$AppItem;->labelLower:Ljava/lang/String;

    iget-object v0, v3, Lcom/thermalzk/ThermalProfiles$AppItem;->pkg:Ljava/lang/String;

    invoke-interface {v5, v0}, Ljava/util/Map;->get(Ljava/lang/Object;)Ljava/lang/Object;

    move-result-object v0

    instance-of v7, v0, Ljava/lang/String;

    if-eqz v7, :cond_7f

    check-cast v0, Ljava/lang/String;

    :goto_71
    iput-object v0, v3, Lcom/thermalzk/ThermalProfiles$AppItem;->mode:Ljava/lang/String;

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$DataLoadTask;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0, v3}, Lcom/thermalzk/ThermalProfiles;->access$700(Lcom/thermalzk/ThermalProfiles;Lcom/thermalzk/ThermalProfiles$AppItem;)V

    invoke-interface {v6, v3}, Ljava/util/List;->add(Ljava/lang/Object;)Z

    goto :goto_3c

    :cond_7c
    iget-object v0, v3, Lcom/thermalzk/ThermalProfiles$AppItem;->pkg:Ljava/lang/String;

    goto :goto_5b

    :cond_7f
    const-string v0, "0"

    goto :goto_71

    :cond_82
    new-instance v0, Lcom/thermalzk/ThermalProfiles$LabelComparator;

    const/4 v1, 0x0

    invoke-direct {v0, v1}, Lcom/thermalzk/ThermalProfiles$LabelComparator;-><init>(Lcom/thermalzk/ThermalProfiles$1;)V

    invoke-static {v6, v0}, Ljava/util/Collections;->sort(Ljava/util/List;Ljava/util/Comparator;)V

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$DataLoadTask;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$900(Lcom/thermalzk/ThermalProfiles;)Landroid/os/Handler;

    move-result-object v0

    new-instance v1, Lcom/thermalzk/ThermalProfiles$PublishTask;

    iget-object v2, p0, Lcom/thermalzk/ThermalProfiles$DataLoadTask;->this$0:Lcom/thermalzk/ThermalProfiles;

    iget v3, p0, Lcom/thermalzk/ThermalProfiles$DataLoadTask;->mGen:I

    invoke-direct {v1, v2, v3, v6}, Lcom/thermalzk/ThermalProfiles$PublishTask;-><init>(Lcom/thermalzk/ThermalProfiles;ILjava/util/List;)V

    invoke-virtual {v0, v1}, Landroid/os/Handler;->post(Ljava/lang/Runnable;)Z

    return-void
.end method
