.class final Lcom/thermalzk/ThermalProfiles$LabelComparator;
.super Ljava/lang/Object;

# interfaces
.implements Ljava/util/Comparator;


# annotations
.annotation system Ldalvik/annotation/EnclosingClass;
    value = Lcom/thermalzk/ThermalProfiles;
.end annotation

.annotation system Ldalvik/annotation/InnerClass;
    accessFlags = 0x1a
    name = "LabelComparator"
.end annotation

.annotation system Ldalvik/annotation/Signature;
    value = {
        "Ljava/lang/Object;",
        "Ljava/util/Comparator",
        "<",
        "Lcom/thermalzk/ThermalProfiles$AppItem;",
        ">;"
    }
.end annotation


# direct methods
.method private constructor <init>()V
    .registers 1

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    return-void
.end method

.method synthetic constructor <init>(Lcom/thermalzk/ThermalProfiles$1;)V
    .registers 2

    invoke-direct {p0}, Lcom/thermalzk/ThermalProfiles$LabelComparator;-><init>()V

    return-void
.end method


# virtual methods
.method public compare(Lcom/thermalzk/ThermalProfiles$AppItem;Lcom/thermalzk/ThermalProfiles$AppItem;)I
    .registers 6

    sget-object v0, Ljava/lang/String;->CASE_INSENSITIVE_ORDER:Ljava/util/Comparator;

    iget-object v1, p1, Lcom/thermalzk/ThermalProfiles$AppItem;->label:Ljava/lang/String;

    iget-object v2, p2, Lcom/thermalzk/ThermalProfiles$AppItem;->label:Ljava/lang/String;

    invoke-interface {v0, v1, v2}, Ljava/util/Comparator;->compare(Ljava/lang/Object;Ljava/lang/Object;)I

    move-result v0

    return v0
.end method

.method public bridge synthetic compare(Ljava/lang/Object;Ljava/lang/Object;)I
    .registers 4

    check-cast p1, Lcom/thermalzk/ThermalProfiles$AppItem;

    check-cast p2, Lcom/thermalzk/ThermalProfiles$AppItem;

    invoke-virtual {p0, p1, p2}, Lcom/thermalzk/ThermalProfiles$LabelComparator;->compare(Lcom/thermalzk/ThermalProfiles$AppItem;Lcom/thermalzk/ThermalProfiles$AppItem;)I

    move-result v0

    return v0
.end method
