import { StatusBar } from "expo-status-bar";
import { openLocalDatabase } from "@kasheer/storage";
import { useEffect, useState } from "react";
import { Platform, SafeAreaView, StyleSheet, Text, View } from "react-native";

const features = [
  { title: "Offline-first", detail: "Keep core checkout available when the network is not." },
  { title: "Your data, your cloud", detail: "Connect storage and sync infrastructure controlled by your business." },
  { title: "Built for your workflow", detail: "Start with an industry template and enable the modules you need." }
];

export default function App() {
  const [databaseStatus, setDatabaseStatus] = useState("Opening local database…");

  useEffect(() => {
    let active = true;
    openLocalDatabase()
      .then(() => { if (active) setDatabaseStatus("Local database ready"); })
      .catch(() => { if (active) setDatabaseStatus("Local database could not be opened"); });
    return () => { active = false; };
  }, []);

  return (
    <SafeAreaView style={styles.safeArea}>
      <StatusBar style="light" />
      <View style={styles.container}>
        <View style={styles.header}>
          <Text style={styles.eyebrow}>POINT OF SALE PLATFORM</Text>
          <Text style={styles.brand}>KaSheer</Text>
          <Text style={styles.subtitle}>One workspace for the way your business works.</Text>
        </View>

        <View style={styles.statusCard}>
          <View style={styles.statusDot} />
          <View style={styles.statusCopy}>
            <Text style={styles.statusTitle}>Foundation workspace</Text>
            <Text style={styles.statusDetail}>{databaseStatus}. No business data has been configured yet.</Text>
          </View>
        </View>

        <View style={styles.featureList}>
          {features.map((feature, index) => (
            <View key={feature.title} style={styles.featureCard}>
              <Text style={styles.featureIndex}>0{index + 1}</Text>
              <View style={styles.featureCopy}>
                <Text style={styles.featureTitle}>{feature.title}</Text>
                <Text style={styles.featureDetail}>{feature.detail}</Text>
              </View>
            </View>
          ))}
        </View>
        <Text style={styles.footer}>Designed for phone, tablet, and desktop · {Platform.OS.toUpperCase()}</Text>
      </View>
    </SafeAreaView>
  );
}

const styles = StyleSheet.create({
  safeArea: { flex: 1, backgroundColor: "#0B1020" },
  container: { flex: 1, width: "100%", maxWidth: 760, alignSelf: "center", paddingHorizontal: 24, paddingTop: 48, paddingBottom: 24 },
  header: { marginBottom: 32 },
  eyebrow: { color: "#8EA0BC", fontSize: 11, fontWeight: "700", letterSpacing: 2 },
  brand: { color: "#F8FAFC", fontSize: 48, fontWeight: "800", letterSpacing: -2, marginTop: 8 },
  subtitle: { color: "#AAB6C8", fontSize: 16, lineHeight: 24, marginTop: 8, maxWidth: 420 },
  statusCard: { flexDirection: "row", alignItems: "flex-start", backgroundColor: "#172238", borderColor: "#293A58", borderWidth: 1, borderRadius: 18, padding: 18, marginBottom: 14 },
  statusDot: { width: 9, height: 9, borderRadius: 9, backgroundColor: "#E5B85C", marginTop: 5, marginRight: 12 },
  statusCopy: { flex: 1 },
  statusTitle: { color: "#F8FAFC", fontSize: 15, fontWeight: "700" },
  statusDetail: { color: "#AAB6C8", fontSize: 13, lineHeight: 20, marginTop: 5 },
  featureList: { gap: 12, marginTop: 8 },
  featureCard: { flexDirection: "row", alignItems: "flex-start", backgroundColor: "#111A2C", borderColor: "#202D43", borderWidth: 1, borderRadius: 16, padding: 17 },
  featureIndex: { color: "#E5B85C", fontSize: 12, fontWeight: "800", marginRight: 16, marginTop: 2 },
  featureCopy: { flex: 1 },
  featureTitle: { color: "#F1F5F9", fontSize: 15, fontWeight: "700" },
  featureDetail: { color: "#91A0B6", fontSize: 13, lineHeight: 20, marginTop: 5 },
  footer: { color: "#65748B", fontSize: 11, textAlign: "center", marginTop: "auto", paddingTop: 28 }
});
