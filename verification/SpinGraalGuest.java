import com.oracle.truffle.api.Truffle;
import dev.oreslang.launcher.OresMain;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;

/** Record the Truffle implementation in the JVM that will actually run this guest. */
public final class SpinGraalGuest {
    public static void main(String[] args) throws Exception {
        String implementation = Truffle.getRuntime().getClass().getName();
        String runtime = switch (implementation) {
            case "com.oracle.truffle.runtime.hotspot.HotSpotTruffleRuntime" -> "optimizing";
            case "com.oracle.truffle.api.impl.DefaultTruffleRuntime" -> "interpreter-only";
            default -> throw new IllegalStateException("Unidentified Truffle runtime " + implementation);
        };
        // The shell profiles keep successful guest stderr private. Leave stdout
        // untouched for the readiness marker and listener port.
        Files.writeString(Path.of(System.getenv("SPIN_GRAAL_PROFILE_DIR"), "runtime.log"),
                "backend=graal mode=jvm-truffle runtime=" + runtime + " implementation=" + implementation
                        + " workers=" + System.getenv("ORES_CONTROL_WORKERS") + "\n",
                StandardOpenOption.CREATE, StandardOpenOption.APPEND);
        OresMain.main(args);
    }
}
