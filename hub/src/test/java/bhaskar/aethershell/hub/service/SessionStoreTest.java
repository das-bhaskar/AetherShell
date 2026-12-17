package bhaskar.aethershell.hub.service;

import org.junit.jupiter.api.Test;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;

import static org.assertj.core.api.Assertions.assertThat;

class SessionStoreTest {

    private final SessionStore store = new SessionStore();

    @Test
    void nothingIsStoredBeforeTheFirstSession() {
        assertThat(store.currentSessionId()).isNull();
        assertThat(store.addFrame("1,1;").outcome()).isEqualTo(SessionStore.AddOutcome.NO_SESSION);
        assertThat(store.currentSnapshot()).isNull();
    }

    @Test
    void sessionIdsAreEightHexCharacters() {
        assertThat(store.startSession()).matches("[a-f0-9]{8}");
    }

    @Test
    void aSnapshotIsACopy() {
        String id = store.startSession();
        store.addFrame("1,1;");
        SessionStore.Snapshot snapshot = store.currentSnapshot();
        store.addFrame("2,2;");

        assertThat(snapshot.id()).isEqualTo(id);
        assertThat(snapshot.frames()).containsExactly("1,1;");
        assertThat(store.currentSnapshot().frames()).containsExactly("1,1;", "2,2;");
    }

    @Test
    void overlappingFramePostsAreAllKept() throws Exception {
        store.startSession();
        int threads = 16;
        int framesEach = 6;
        ExecutorService pool = Executors.newFixedThreadPool(threads);
        CountDownLatch go = new CountDownLatch(1);
        List<Future<?>> done = new ArrayList<>();
        for (int t = 0; t < threads; t++) {
            int thread = t;
            done.add(pool.submit(() -> {
                go.await();
                for (int i = 0; i < framesEach; i++) {
                    store.addFrame(thread + "," + i + ";");
                }
                return null;
            }));
        }
        go.countDown();
        for (Future<?> f : done) f.get(30, TimeUnit.SECONDS);
        pool.shutdown();

        Set<String> expected = new HashSet<>();
        for (int t = 0; t < threads; t++) {
            for (int i = 0; i < framesEach; i++) expected.add(t + "," + i + ";");
        }
        List<String> stored = store.currentSnapshot().frames();
        assertThat(stored).hasSize(threads * framesEach);
        assertThat(new HashSet<>(stored)).isEqualTo(expected);
    }

    @Test
    void framePostsDuringSessionRotationNeitherFailNorGetLost() throws Exception {
        store.startSession();
        int posters = 4;
        int framesEach = 2000;
        Map<String, AtomicInteger> storedPerSession = new ConcurrentHashMap<>();
        AtomicBoolean posting = new AtomicBoolean(true);
        ExecutorService pool = Executors.newFixedThreadPool(posters + 1);
        CountDownLatch go = new CountDownLatch(1);

        Future<?> rotator = pool.submit(() -> {
            go.await();
            while (posting.get()) store.startSession();
            return null;
        });
        List<Future<?>> done = new ArrayList<>();
        for (int t = 0; t < posters; t++) {
            done.add(pool.submit(() -> {
                go.await();
                for (int i = 0; i < framesEach; i++) {
                    SessionStore.AddResult added = store.addFrame(i + "," + i + ";");
                    assertThat(added.outcome()).isNotEqualTo(SessionStore.AddOutcome.NO_SESSION);
                    if (added.outcome() == SessionStore.AddOutcome.STORED) {
                        storedPerSession.computeIfAbsent(added.sessionId(), k -> new AtomicInteger()).incrementAndGet();
                    }
                }
                return null;
            }));
        }
        go.countDown();
        for (Future<?> f : done) f.get(60, TimeUnit.SECONDS);
        posting.set(false);
        rotator.get(30, TimeUnit.SECONDS);
        pool.shutdown();

        // No session ever held more than the limit, and the session that is current
        // now holds every frame that was reported as stored in it.
        assertThat(storedPerSession.values()).allSatisfy(
                n -> assertThat(n.get()).isLessThanOrEqualTo(SessionStore.MAX_FRAMES_PER_SESSION));
        SessionStore.Snapshot last = store.currentSnapshot();
        AtomicInteger expected = storedPerSession.getOrDefault(last.id(), new AtomicInteger());
        assertThat(last.frames()).hasSize(expected.get());
    }

    @Test
    void aSessionAcceptsAtMostTheFrameLimit() {
        String id = store.startSession();
        for (int i = 0; i < SessionStore.MAX_FRAMES_PER_SESSION; i++) {
            assertThat(store.addFrame("1,1;")).isEqualTo(new SessionStore.AddResult(SessionStore.AddOutcome.STORED, id));
        }
        assertThat(store.addFrame("1,1;").outcome()).isEqualTo(SessionStore.AddOutcome.SESSION_FULL);
        assertThat(store.currentSnapshot().frames()).hasSize(SessionStore.MAX_FRAMES_PER_SESSION);

        store.startSession();
        assertThat(store.addFrame("1,1;").outcome()).isEqualTo(SessionStore.AddOutcome.STORED);
    }

    @Test
    void onlyTheMostRecentResultsAreKept() {
        List<String> ids = new ArrayList<>();
        for (int i = 0; i < SessionStore.RESULTS_KEPT + 5; i++) {
            String id = store.startSession();
            ids.add(id);
            store.putResult(id, Map.of("status", "success", "n", i));
        }

        for (String old : ids.subList(0, 5)) {
            assertThat(store.getResult(old)).isNull();
        }
        for (String recent : ids.subList(5, ids.size())) {
            assertThat(store.getResult(recent)).isNotNull();
        }
    }
}
