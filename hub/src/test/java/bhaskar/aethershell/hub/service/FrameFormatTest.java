package bhaskar.aethershell.hub.service;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

class FrameFormatTest {

    @Test
    void acceptsAFrameAsTheDsSendsIt() {
        // The DS ends every point with a semicolon and marks each pen lift with 255,255.
        assertThat(FrameFormat.normalize("10,10;20,15;255,255;40,40;255,255;", true))
                .isEqualTo("10,10;20,15;255,255;40,40;255,255;");
    }

    @Test
    void acceptsAFrameWithoutTheFinalSemicolon() {
        assertThat(FrameFormat.normalize("10,10;20,15;30,20;255,255", true))
                .isEqualTo("10,10;20,15;30,20;255,255;");
    }

    @Test
    void acceptsTheFullCoordinateRangeAndSurroundingWhitespace() {
        assertThat(FrameFormat.normalize(" 0,0;255,191;255,255;\r\n", true)).isEqualTo("0,0;255,191;255,255;");
    }

    @ParameterizedTest
    @ValueSource(strings = {
            "", " ", ";", "10", "10,", ",10", "10,10;;20,20;", "10,10;abc;", "256,10;", "10,256;",
            "1000,1;", "-1,5;", "1.5,2;", "10 ,10;", "10,10,10;", "x,y;", "10;10;"})
    void rejectsMalformedFrames(String body) {
        assertThatThrownBy(() -> FrameFormat.normalize(body, true)).isInstanceOf(IllegalArgumentException.class);
    }

    @Test
    void namesTheFirstMalformedPoint() {
        assertThatThrownBy(() -> FrameFormat.normalize("1,1;2,2;300,3;", true))
                .hasMessage("Point 3 is not of the form x,y with values from 0 to 255");
    }

    @Test
    void aCutOffUploadKeepsTheWholePointsAndDropsTheRest() {
        assertThat(FrameFormat.normalize("10,10;20,20;3", false)).isEqualTo("10,10;20,20;");
        assertThat(FrameFormat.normalize("10,10;20,20;30,3", false)).isEqualTo("10,10;20,20;");
        assertThat(FrameFormat.normalize("10,10;20,20;", false)).isEqualTo("10,10;20,20;");
    }

    @Test
    void aCutOffUploadWithNoWholePointIsRejected() {
        assertThatThrownBy(() -> FrameFormat.normalize("10,1", false)).isInstanceOf(IllegalArgumentException.class);
        assertThatThrownBy(() -> FrameFormat.normalize("", false)).isInstanceOf(IllegalArgumentException.class);
    }

    @Test
    void aCutOffUploadIsStillValidated() {
        assertThatThrownBy(() -> FrameFormat.normalize("10,10;999,1;20,2", false))
                .isInstanceOf(IllegalArgumentException.class);
    }
}
